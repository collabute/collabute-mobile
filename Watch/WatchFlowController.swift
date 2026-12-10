import Audio
import AVFoundation
import FlowCore
import Foundation
import Networking
import Observation
import os
import WatchKit
import WatchSync

private let watchFlowLog = Logger(subsystem: "com.collabute.mobile.watchkitapp", category: "flow")

/// One finished Flow dictation kept on Apple Watch so the user can re-copy it
/// to their iPhone / Universal Clipboard in a single tap.
struct WatchFlowEntry: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let text: String
    let date: Date
}

/// Flow on Apple Watch: tap the orb, double-tap your fingers, or press the
/// Action Button to dictate. Speech streams live over the same AI Gateway
/// transcription pipeline as iOS & Desktop, gets cleaned via
/// `/api/ai/dictation-clean`, and is pushed straight to the paired iPhone's
/// clipboard (and Apple Universal Clipboard for Mac/iPad).
@MainActor
@Observable
final class WatchFlowController {
    enum Phase: Equatable, Sendable {
        case idle
        case starting
        case listening
        case cleaning
        case copied(text: String, copiedImmediately: Bool)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .starting, .listening, .cleaning: return true
            default: return false
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var liveText = ""
    private(set) var history: [WatchFlowEntry] = []
    private(set) var startedAt: Date?
    var level: Float { capture?.level ?? 0 }

    /// Set to true when voice consent hasn't been accepted yet; the UI presents
    /// the Watch disclosure sheet and resumes `start()` on allow.
    var needsVoiceConsent = false

    private let sessionManager: WatchSessionManager
    private let api: FlowAPI
    private let tokens: FlowSpareToken
    private var capture: FlowAudioCapture?
    private var stream: FlowTranscriptionStream?
    private var pump: Task<Void, Never>?
    private var opening: Task<Void, Error>?
    private var listener: Task<Void, Never>?
    private var reopening: Task<Bool, Never>?
    private var quietStop: Task<Void, Never>?
    private var safetyStop: Task<Void, Never>?
    private var finishWaiter: (id: UUID, continuation: CheckedContinuation<String?, Never>)?
    private var microphone: MicrophoneArbiter.Lease?
    private var heardBefore = ""
    private var streamAudio = Data()
    private var reopenCount = 0
    private var lastHeardAt = Date.now

    private static let maxReopens = 3
    private static let maxDuration: Duration = .seconds(5 * 60)
    private static let maxReplayBytes = 24_000 * 2 * 30 // 30s at 24 kHz 16-bit PCM
    private static let historyKey = "collabute.watch.flow.history.v1"
    private static let historyLimit = 25

    init(sessionManager: WatchSessionManager) {
        self.sessionManager = sessionManager
        let api = FlowAPI(client: sessionManager.apiClient)
        self.api = api
        self.tokens = FlowSpareToken(mint: { [api] in try await api.voiceToken() })
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([WatchFlowEntry].self, from: data) {
            history = saved
        }
    }

    func warmUp() {
        guard sessionManager.isSignedIn else { return }
        Task { await tokens.warm() }
    }

    func toggle(autoStop: Bool = true) async {
        if phase.isActive {
            await stop()
        } else {
            await start(autoStop: autoStop)
        }
    }

    func start(autoStop: Bool = true) async {
        guard !phase.isActive else { return }
        guard sessionManager.isSignedIn else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Sign in on Collabute for iPhone first.")
            return
        }
        guard VoiceConsent.shared.isGranted else {
            needsVoiceConsent = true
            return
        }

        guard await microphoneAllowed() else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Allow Microphone access in Watch Settings.")
            return
        }

        do {
            microphone = try MicrophoneArbiter.shared.acquire(.flow) { [weak self] in
                // Stop capture synchronously so the new owner (meeting recording)
                // can activate AVAudioSession immediately without racing.
                self?.capture?.stop()
                self?.capture = nil
                Task { @MainActor in await self?.stop() }
            }
        } catch {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed(error.localizedDescription)
            return
        }

        phase = .starting
        liveText = ""
        heardBefore = ""
        streamAudio = Data()
        reopenCount = 0
        startedAt = .now

        let cap = FlowAudioCapture()
        cap.onLost = { [weak self] in
            Task { @MainActor in await self?.stop() }
        }
        do {
            try cap.start()
        } catch {
            releaseResources()
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Couldn't access the Watch microphone.")
            return
        }
        capture = cap
        phase = .listening
        WKInterfaceDevice.current().play(.start)

        // Start pumping audio chunks right away while the WebSocket connects so
        // the user's very first words are buffered and replayed cleanly.
        let audioStream = cap.chunks
        pump = Task { [weak self] in
            for await chunk in audioStream {
                guard let self else { return }
                self.appendReplay(chunk)
                if let active = self.stream {
                    await active.send(chunk)
                }
            }
        }

        opening = Task { [weak self] in
            guard let self else { return }
            try await self.openStream()
        }

        if autoStop {
            startQuietStop()
        }
        safetyStop = Task { [weak self] in
            try? await Task.sleep(for: Self.maxDuration)
            guard let self, !Task.isCancelled, self.phase == .listening else { return }
            await self.stop()
        }
    }

    func stop() async {
        guard phase == .starting || phase == .listening else { return }
        WKInterfaceDevice.current().play(.click)
        phase = .cleaning
        quietStop?.cancel()
        quietStop = nil
        safetyStop?.cancel()
        safetyStop = nil

        // Stop mic capture and drain any last audio frames.
        capture?.stop()
        capture = nil
        await pump?.value
        pump = nil

        // Wait for initial connection or an in-flight reconnect.
        var connectError: Error?
        if let opening {
            do { try await opening.value } catch { connectError = error }
            self.opening = nil
        }
        _ = await reopening?.value

        var finalText = ""
        if let active = stream {
            await active.finishAudio()
            let waited = await waitForFinish(timeout: .seconds(4))
            if let waited {
                finalText = waited
            } else {
                finalText = await active.text
            }
            await active.close()
            stream = nil
        }
        listener?.cancel()
        listener = nil
        releaseResources()

        let combined = joined(heardBefore, finalText)
        if combined.isEmpty {
            if let connectError {
                WKInterfaceDevice.current().play(.failure)
                phase = .failed(Self.userMessage(for: connectError))
            } else {
                phase = .idle
                liveText = ""
            }
            return
        }

        liveText = combined
        let cleaned: String
        do {
            cleaned = try await api.clean(combined, app: "watchOS")
        } catch {
            watchFlowLog.warning("dictation cleanup failed, using raw transcript: \(error.localizedDescription, privacy: .public)")
            cleaned = combined
        }

        let delivery = WatchFlowDelivery(text: cleaned)
        remember(cleaned)
        liveText = cleaned
        let copiedImmediately = await sessionManager.deliverFlowToClipboard(delivery)
        WKInterfaceDevice.current().play(.success)
        phase = .copied(text: cleaned, copiedImmediately: copiedImmediately)
    }

    func recopy(_ entry: WatchFlowEntry) async {
        let delivery = WatchFlowDelivery(text: entry.text)
        let copiedImmediately = await sessionManager.deliverFlowToClipboard(delivery)
        WKInterfaceDevice.current().play(.success)
        liveText = entry.text
        phase = .copied(text: entry.text, copiedImmediately: copiedImmediately)
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    func resetForSignOut() {
        Task { await tokens.clear() }
        clearHistory()
        if !phase.isActive {
            phase = .idle
            liveText = ""
        }
    }

    // MARK: - Stream lifecycle

    private func openStream() async throws {
        let token = try await tokens.take()
        guard let url = token.webSocketURL else {
            throw APIError.invalidURL
        }
        let s = FlowTranscriptionStream(url: url, token: token.token)
        try await s.open()
        stream = s

        // Replay audio buffered while the socket was opening.
        let buffered = streamAudio
        if !buffered.isEmpty {
            await s.send(buffered)
        }

        listener?.cancel()
        listener = Task { [weak self] in
            for await event in s.events {
                guard let self, !Task.isCancelled else { return }
                await self.handleStreamEvent(event)
            }
        }
    }

    private func handleStreamEvent(_ event: FlowTranscriptionStream.Event) async {
        switch event {
        case .heard(let text):
            let full = joined(heardBefore, text)
            if full != liveText {
                liveText = full
                lastHeardAt = .now
            }
        case .finished(let text):
            if phase == .cleaning {
                finishWaiter?.continuation.resume(returning: text)
                finishWaiter = nil
            } else if phase == .listening {
                heardBefore = joined(heardBefore, text)
                streamAudio = Data()
                guard await !reopenStream(keepingTextOfOld: false), phase == .listening else { return }
                await stop()
            }
        case .failed(let message):
            if phase == .cleaning {
                finishWaiter?.continuation.resume(returning: nil)
                finishWaiter = nil
            } else if phase == .listening {
                guard await !reopenStream(keepingTextOfOld: true), phase == .listening else { return }
                if heardBefore.isEmpty {
                    capture?.stop()
                    capture = nil
                    releaseResources()
                    WKInterfaceDevice.current().play(.failure)
                    phase = .failed(message)
                } else {
                    await stop()
                }
            }
        }
    }

    private func reopenStream(keepingTextOfOld keepText: Bool) async -> Bool {
        let old = stream
        stream = nil
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            if keepText {
                let oldText = await old?.text ?? ""
                if !oldText.isEmpty { self.streamAudio = Data() }
                self.heardBefore = self.joined(self.heardBefore, oldText)
            }
            await old?.close()
            guard self.reopenCount < Self.maxReopens else { return false }
            if self.phase != .listening && self.streamAudio.isEmpty { return false }
            self.reopenCount += 1
            do {
                try await self.openStream()
                return true
            } catch {
                return false
            }
        }
        reopening = task
        let ok = await task.value
        if reopening == task { reopening = nil }
        return ok
    }

    private func waitForFinish(timeout: Duration) async -> String? {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            finishWaiter = (id, continuation)
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard let self, self.finishWaiter?.id == id else { return }
                self.finishWaiter = nil
                continuation.resume(returning: nil)
            }
        }
    }

    private func startQuietStop() {
        quietStop?.cancel()
        lastHeardAt = .now
        quietStop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.phase == .listening else { return }
                let quiet = Date.now.timeIntervalSince(self.lastHeardAt)
                if FlowAutoStop.shouldStop(quietFor: quiet, heard: self.liveText) {
                    self.quietStop = nil
                    await self.stop()
                    return
                }
            }
        }
    }

    private func appendReplay(_ chunk: Data) {
        streamAudio.append(chunk)
        if streamAudio.count > Self.maxReplayBytes {
            streamAudio.removeFirst(streamAudio.count - Self.maxReplayBytes)
        }
    }

    private func remember(_ text: String) {
        history.insert(WatchFlowEntry(id: UUID(), text: text, date: .now), at: 0)
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
        }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    private func releaseResources() {
        MicrophoneArbiter.shared.release(microphone)
        microphone = nil
    }

    private func joined(_ a: String, _ b: String) -> String {
        [a, b].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func userMessage(for error: Error) -> String {
        if let api = error as? APIError {
            if case .unauthorized = api { return "Sign in on Collabute for iPhone." }
            return api.userMessage
        }
        return (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Flow. Try again."
    }
}
