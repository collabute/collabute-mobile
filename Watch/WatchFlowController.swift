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
/// Action Button to dictate.
///
/// Audio is captured at 16 kHz mono 16-bit PCM and transcribed over HTTPS
/// (`/api/ai/flow-transcribe`; watchOS blocks the streaming WebSocket). To keep
/// "Done" fast, the take is cut at natural pauses while the user speaks and
/// each piece is transcribed in the background, so only the last few seconds
/// are left when they stop. Text appears live as pieces come back.
@MainActor
@Observable
final class WatchFlowController {
    enum Phase: Equatable, Sendable {
        case idle
        case listening
        /// Stopped: finishing the last piece and polishing the text.
        case finishing
        case done(text: String)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .listening, .finishing: return true
            default: return false
            }
        }

        var isPresented: Bool { self != .idle }
    }

    enum Delivery: Equatable, Sendable {
        case none
        case sending
        case copied
        /// iPhone has the text; iOS needs a tap there before it can copy.
        case tapOnPhone(alert: Bool)
        case queued
    }

    private(set) var phase: Phase = .idle
    private(set) var delivery: Delivery = .none
    /// Transcript so far: live while listening, final once done.
    private(set) var liveText = ""
    private(set) var history: [WatchFlowEntry] = []
    private(set) var startedAt: Date?
    /// Recent loudness samples (0…1, newest last) for the live waveform.
    private(set) var levels: [Float] = []

    /// Set to true when voice consent hasn't been accepted yet; the UI presents
    /// the Watch disclosure sheet and resumes `start()` on allow.
    var needsVoiceConsent = false

    private let sessionManager: WatchSessionManager
    private let api: FlowAPI

    @ObservationIgnored private var capture: FlowAudioCapture?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private var quietStop: Task<Void, Never>?
    @ObservationIgnored private var safetyStop: Task<Void, Never>?
    @ObservationIgnored private var finishing: Task<Void, Never>?
    @ObservationIgnored private var microphone: MicrophoneArbiter.Lease?
    /// Bumped on every start/cancel so late network replies from an old take are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isStopping = false

    @ObservationIgnored private var segmenter = FlowTakeSegmenter(bytesPerSecond: WatchFlowController.bytesPerSecond)
    @ObservationIgnored private var totalBytes = 0
    @ObservationIgnored private var lastSpeechAt = Date.now
    @ObservationIgnored private var displayLevel: Float = 0
    @ObservationIgnored private var peakLevel: Float = 0

    // Pieces already sent for transcription, in order.
    @ObservationIgnored private var pieces: [Task<String, Error>] = []
    @ObservationIgnored private var pieceTexts: [Int: String] = [:]

    nonisolated private static let sampleRate = 16_000
    nonisolated private static let bytesPerSecond = sampleRate * 2 // 16-bit mono PCM
    private static let maxAudioBytes = 14_000_000 // ~7.3 minutes
    private static let maxDuration: Duration = .seconds(5 * 60)
    private static let silenceAutoStopSeconds: TimeInterval = 2.4
    private static let levelHistory = 40
    nonisolated private static let cleanTimeout: Duration = .seconds(4)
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

        generation += 1
        resetTake()
        startedAt = .now

        // Refresh the access token while the user talks, not after Done.
        Task { _ = await sessionManager.validAccessToken() }

        let cap = FlowAudioCapture(sampleRate: Self.sampleRate)
        cap.onLost = { [weak self] in
            Task { @MainActor in await self?.stop() }
        }
        do {
            try cap.start()
        } catch {
            releaseMicrophone()
            WKInterfaceDevice.current().play(.failure)
            watchFlowLog.error("watch flow mic start failed: \(error.localizedDescription, privacy: .public)")
            phase = .failed("Couldn't start the Watch microphone.")
            return
        }
        capture = cap
        delivery = .none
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
        // Done, auto-stop, the Action Button and the size cap can all land at once.
        guard phase == .listening, !isStopping else { return }
        isStopping = true
        defer { isStopping = false }
        let gen = generation
        WKInterfaceDevice.current().play(.click)
        quietStop?.cancel()
        quietStop = nil
        safetyStop?.cancel()
        safetyStop = nil

        capture?.stop()
        capture = nil
        await pump?.value
        guard gen == generation else { return } // cancelled while draining
        pump = nil
        releaseMicrophone()
        watchFlowLog.info("watch flow stop: \(self.totalBytes) bytes, \(self.pieces.count) pieces sent early, peak level \(self.peakLevel)")

        guard totalBytes >= Self.bytesPerSecond / 4 else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("No audio captured. Hold your Watch closer and try again.")
            return
        }

        // Send what's left, unless it's only the silence after the last piece.
        if let tail = segmenter.finish(minBytes: Self.bytesPerSecond / 4) {
            sendPiece(tail)
        }
        phase = .finishing

        let sent = pieces
        finishing = Task { [weak self] in
            await self?.finish(pieces: sent, generation: gen)
        }
    }

    func cancel() {
        generation += 1
        quietStop?.cancel()
        quietStop = nil
        safetyStop?.cancel()
        safetyStop = nil
        capture?.stop()
        capture = nil
        pump?.cancel()
        pump = nil
        finishing?.cancel()
        finishing = nil
        pieces.forEach { $0.cancel() }
        resetTake()
        releaseMicrophone()
        phase = .idle
        delivery = .none
    }

    func dismiss() {
        guard !phase.isActive else { return }
        phase = .idle
        delivery = .none
        liveText = ""
        levels = []
    }

    /// Sends a past dictation to the iPhone again. Returns what happened.
    @discardableResult
    func recopy(_ entry: WatchFlowEntry) async -> WatchSessionManager.FlowDeliveryOutcome {
        let outcome = await sessionManager.deliverFlowToClipboard(WatchFlowDelivery(text: entry.text))
        WKInterfaceDevice.current().play(outcome == .copied ? .success : .click)
        return outcome
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    func resetForSignOut() {
        cancel()
        clearHistory()
    }

    // MARK: - Audio

    private func resetTake() {
        liveText = ""
        levels = []
        segmenter = FlowTakeSegmenter(bytesPerSecond: Self.bytesPerSecond)
        totalBytes = 0
        lastSpeechAt = .now
        displayLevel = 0
        peakLevel = 0
        pieces = []
        pieceTexts = [:]
    }

    private func appendAudio(_ chunk: Data) {
        guard phase == .listening, !chunk.isEmpty else { return }
        let room = Self.maxAudioBytes - totalBytes
        guard room > 0 else {
            Task { await self.stop() }
            return
        }
        let accepted = room >= chunk.count ? chunk : chunk.prefix(room & ~1)
        totalBytes += accepted.count

        let level = FlowTakeSegmenter.loudness(of: accepted)
        peakLevel = max(peakLevel, level)
        // Fast attack, gentle release, so bars feel alive but not jittery.
        displayLevel = max(level, displayLevel * 0.72)
        levels.append(displayLevel)
        if levels.count > Self.levelHistory {
            levels.removeFirst(levels.count - Self.levelHistory)
        }
        if level >= segmenter.speechThreshold {
            lastSpeechAt = .now
        }

        // Transcribe at natural pauses so Done only waits for the last few seconds.
        if let piece = segmenter.append(Data(accepted), level: level) {
            sendPiece(piece)
        }
    }

    private func sendPiece(_ pcm: Data) {
        let index = pieces.count
        let gen = generation
        let api = self.api
        let task = Task.detached(priority: .userInitiated) { () throws -> String in
            try await Self.transcribe(pcm, api: api)
        }
        pieces.append(task)
        Task { [weak self] in
            let text = try? await task.value
            self?.pieceFinished(index: index, text: text, generation: gen)
        }
    }

    private func pieceFinished(index: Int, text: String?, generation gen: Int) {
        guard gen == generation, phase.isActive, let text, !text.isEmpty else { return }
        pieceTexts[index] = text
        liveText = (0..<pieces.count).compactMap { pieceTexts[$0] }.joined(separator: " ")
    }

    /// One retry for a dropped connection; the Watch network hop is flaky.
    private nonisolated static func transcribe(_ pcm: Data, api: FlowAPI) async throws -> String {
        do {
            return try await api.transcribe(pcm16BitMono: pcm, sampleRate: sampleRate, encoding: .muLaw)
        } catch {
            if Task.isCancelled { throw error }
            if let apiError = error as? APIError {
                switch apiError {
                case .unauthorized, .forbidden, .rateLimited, .invalidParameter: throw error
                default: break
                }
            }
            try await Task.sleep(for: .milliseconds(400))
            return try await api.transcribe(pcm16BitMono: pcm, sampleRate: sampleRate, encoding: .muLaw)
        }
    }

    // MARK: - Finish

    private func finish(pieces sent: [Task<String, Error>], generation gen: Int) async {
        var texts: [String] = []
        do {
            for piece in sent {
                texts.append(try await piece.value)
            }
        } catch {
            guard gen == generation else { return }
            watchFlowLog.error("watch flow transcribe failed: \(error.localizedDescription, privacy: .public)")
            WKInterfaceDevice.current().play(.failure)
            phase = .failed(Self.userMessage(for: error))
            return
        }
        guard gen == generation else { return }

        let raw = texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !raw.isEmpty else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Didn't catch any speech. Try speaking closer to the Watch.")
            return
        }
        liveText = raw

        let cleaned = await cleanWithTimeout(raw)
        guard gen == generation else { return }

        remember(cleaned)
        liveText = cleaned
        delivery = .sending
        phase = .done(text: cleaned)
        WKInterfaceDevice.current().play(.success)

        let outcome = await sessionManager.deliverFlowToClipboard(WatchFlowDelivery(text: cleaned))
        guard gen == generation, phase == .done(text: cleaned) else { return }
        switch outcome {
        case .copied: delivery = .copied
        case .waitingOnPhone(let alert): delivery = .tapOnPhone(alert: alert)
        case .queued: delivery = .queued
        }
    }

    /// Polishes the text, but never makes the user wait more than a few seconds for it.
    private func cleanWithTimeout(_ raw: String) async -> String {
        let api = self.api
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                do {
                    return try await api.clean(raw, app: "watchOS")
                } catch {
                    watchFlowLog.warning("watch flow cleanup failed, using raw transcript: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(for: Self.cleanTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            let cleaned = first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return cleaned.isEmpty ? raw : cleaned
        }
    }

    private func startQuietStop() {
        quietStop?.cancel()
        quietStop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.phase == .listening else { return }
                guard self.segmenter.heardSpeech else { continue }
                let quiet = Date.now.timeIntervalSince(self.lastSpeechAt)
                let seconds = Double(self.totalBytes) / Double(Self.bytesPerSecond)
                if quiet >= Self.silenceAutoStopSeconds, seconds >= 1.0 {
                    self.quietStop = nil
                    await self.stop()
                    return
                }
            }
        }
    }

    #if DEBUG
    /// Simulator screenshots of each screen without a signed-in phone:
    /// `CB_DEV_WATCH_FLOW_STATE=listening|finishing|done|copied|failed`.
    func applyDebugState(_ name: String) {
        startedAt = .now.addingTimeInterval(-7)
        levels = (0..<Self.levelHistory).map { i in
            let x = Double(i)
            return Float(max(0, min(1, 0.45 + 0.35 * sin(x * 0.7) * cos(x * 0.23))))
        }
        let sample = "Let's move the design review to Thursday and send the deck to Sam before lunch."
        switch name {
        case "listening":
            liveText = "Let's move the design review to Thursday"
            phase = .listening
        case "finishing":
            liveText = "Let's move the design review to Thursday and send the deck"
            phase = .finishing
        case "done":
            liveText = sample
            delivery = .tapOnPhone(alert: true)
            phase = .done(text: sample)
        case "copied":
            liveText = sample
            delivery = .copied
            phase = .done(text: sample)
        case "failed":
            phase = .failed("Network connection failed. Please try again.")
        default:
            break
        }
    }
    #endif

    // MARK: - Helpers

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

    private func releaseMicrophone() {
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
