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

/// Flow on Apple Watch: tap Flow, double-tap your fingers, or press the
/// Action Button to dictate. Audio is captured at 16 kHz mono 16-bit PCM,
/// transcribed over pure HTTPS REST (`/api/ai/flow-transcribe` — immune to
/// watchOS WebSocket NECP restrictions), polished via `/api/ai/dictation-clean`,
/// and pushed straight to the paired iPhone's clipboard & Universal Clipboard.
@MainActor
@Observable
final class WatchFlowController {
    enum Phase: Equatable, Sendable {
        case idle
        case listening
        case transcribing
        case cleaning
        case copied(text: String, copiedImmediately: Bool)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .listening, .transcribing, .cleaning: return true
            default: return false
            }
        }

        var isPresented: Bool {
            self != .idle
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var liveText = ""
    private(set) var history: [WatchFlowEntry] = []
    private(set) var startedAt: Date?
    private(set) var capturedSeconds: Double = 0
    var level: Float { capture?.level ?? 0 }

    /// Set to true when voice consent hasn't been accepted yet; the UI presents
    /// the Watch disclosure sheet and resumes `start()` on allow.
    var needsVoiceConsent = false

    private let sessionManager: WatchSessionManager
    private let api: FlowAPI
    private var capture: FlowAudioCapture?
    private var pump: Task<Void, Never>?
    private var quietStop: Task<Void, Never>?
    private var safetyStop: Task<Void, Never>?
    private var microphone: MicrophoneArbiter.Lease?
    private var recordedPCM = Data()
    private var heardSpeech = false
    private var lastSpeechAt = Date.now

    private static let sampleRate = 16_000
    private static let bytesPerSecond = sampleRate * 2 // 16-bit mono PCM
    private static let maxAudioBytes = 14_000_000 // ~7.3 minutes, under server 16 MB WAV cap
    private static let maxDuration: Duration = .seconds(5 * 60)
    private static let speechThreshold: Float = 0.04
    private static let silenceAutoStopSeconds: TimeInterval = 2.4
    private static let historyKey = "collabute.watch.flow.history.v1"
    private static let historyLimit = 25

    init(sessionManager: WatchSessionManager) {
        self.sessionManager = sessionManager
        self.api = FlowAPI(client: sessionManager.apiClient)
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([WatchFlowEntry].self, from: data) {
            history = saved
        }
    }

    /// Kept for App lifecycle compatibility; REST transcription needs no warm socket.
    func warmUp() {}

    func toggle(autoStop: Bool = true) async {
        if phase == .listening {
            await stop()
        } else if !phase.isActive {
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
                self?.capture?.stop()
                self?.capture = nil
                Task { @MainActor in await self?.stop() }
            }
        } catch {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed(error.localizedDescription)
            return
        }

        liveText = ""
        recordedPCM = Data()
        recordedPCM.reserveCapacity(Self.bytesPerSecond * 15)
        capturedSeconds = 0
        heardSpeech = false
        lastSpeechAt = .now
        startedAt = .now

        let cap = FlowAudioCapture(sampleRate: Self.sampleRate)
        cap.onLost = { [weak self] in
            Task { @MainActor in await self?.stop() }
        }
        do {
            try cap.start()
        } catch {
            releaseResources()
            WKInterfaceDevice.current().play(.failure)
            watchFlowLog.error("watch flow mic start failed: \(error.localizedDescription, privacy: .public)")
            phase = .failed("Couldn't start the Watch microphone.")
            return
        }
        capture = cap
        phase = .listening
        WKInterfaceDevice.current().play(.start)

        let audioStream = cap.chunks
        pump = Task { [weak self] in
            for await chunk in audioStream {
                guard let self else { return }
                self.appendAudio(chunk)
            }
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
        guard phase == .listening else { return }
        WKInterfaceDevice.current().play(.click)
        quietStop?.cancel()
        quietStop = nil
        safetyStop?.cancel()
        safetyStop = nil

        capture?.stop()
        capture = nil
        await pump?.value
        pump = nil
        releaseResources()

        let pcm = recordedPCM
        recordedPCM = Data()

        // Need at least ~0.25s of audio to transcribe.
        guard pcm.count >= Self.bytesPerSecond / 4 else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("No audio captured. Hold your Watch closer and try again.")
            return
        }

        phase = .transcribing
        let transcript: String
        do {
            transcript = try await api.transcribe(pcm16BitMono: pcm, sampleRate: Self.sampleRate)
        } catch {
            watchFlowLog.error("watch flow transcribe failed: \(error.localizedDescription, privacy: .public)")
            WKInterfaceDevice.current().play(.failure)
            phase = .failed(Self.userMessage(for: error))
            return
        }

        guard !transcript.isEmpty else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Didn't catch any speech. Try speaking closer to the Watch.")
            return
        }

        liveText = transcript
        phase = .cleaning
        let cleaned: String
        do {
            cleaned = try await api.clean(transcript, app: "watchOS")
        } catch {
            watchFlowLog.warning("watch flow cleanup failed, using raw transcript: \(error.localizedDescription, privacy: .public)")
            cleaned = transcript
        }

        let delivery = WatchFlowDelivery(text: cleaned)
        remember(cleaned)
        liveText = cleaned
        let copiedImmediately = await sessionManager.deliverFlowToClipboard(delivery)
        WKInterfaceDevice.current().play(.success)
        phase = .copied(text: cleaned, copiedImmediately: copiedImmediately)
    }

    func cancel() {
        quietStop?.cancel()
        quietStop = nil
        safetyStop?.cancel()
        safetyStop = nil
        capture?.stop()
        capture = nil
        pump?.cancel()
        pump = nil
        recordedPCM = Data()
        releaseResources()
        phase = .idle
        liveText = ""
    }

    func dismiss() {
        guard !phase.isActive else { return }
        phase = .idle
        liveText = ""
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
        cancel()
        clearHistory()
    }

    // MARK: - Internals

    private func appendAudio(_ chunk: Data) {
        let remaining = Self.maxAudioBytes - recordedPCM.count
        if remaining > 0 {
            recordedPCM.append(chunk.prefix(remaining))
            capturedSeconds = Double(recordedPCM.count) / Double(Self.bytesPerSecond)
        }
        if (capture?.level ?? 0) >= Self.speechThreshold {
            heardSpeech = true
            lastSpeechAt = .now
        }
        if recordedPCM.count >= Self.maxAudioBytes, phase == .listening {
            Task { await self.stop() }
        }
    }

    private func startQuietStop() {
        quietStop?.cancel()
        quietStop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.phase == .listening else { return }
                if (self.capture?.level ?? 0) >= Self.speechThreshold {
                    self.heardSpeech = true
                    self.lastSpeechAt = .now
                }
                guard self.heardSpeech else { continue }
                let quiet = Date.now.timeIntervalSince(self.lastSpeechAt)
                if quiet >= Self.silenceAutoStopSeconds, self.capturedSeconds >= 1.0 {
                    self.quietStop = nil
                    await self.stop()
                    return
                }
            }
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

    private static func userMessage(for error: Error) -> String {
        if let api = error as? APIError {
            if case .unauthorized = api { return "Sign in on Collabute for iPhone." }
            return api.userMessage
        }
        return (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Flow. Try again."
    }
}
