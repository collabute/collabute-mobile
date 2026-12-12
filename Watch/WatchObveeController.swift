import Audio
import AVFoundation
import FlowCore
import Foundation
import Networking
import Observation
import os
import WatchKit

private let obveeLog = Logger(subsystem: "com.collabute.mobile.watchkitapp", category: "obvee")

/// A hands-free call with Obvee from the wrist.
///
/// watchOS blocks the realtime WebSocket the iPhone uses, so a call is a loop
/// of turns over HTTPS:
/// 1. Listen, ending the turn on a short pause after speech.
/// 2. Transcribe the turn as 8 kHz μ-law (`/api/ai/flow-transcribe`): ~8 KB/s,
///    small enough for the Bluetooth hop to the iPhone.
/// 3. Stream the agent's reply (`/api/chat/voice-turn`, SSE) and show
///    progress while it works.
/// 4. Speak the reply on the Watch, then listen again.
/// The microphone is off while Obvee thinks or speaks, so it never hears itself.
@MainActor
@Observable
final class WatchObveeController: NSObject {
    enum Phase: Equatable, Sendable {
        case idle
        case listening
        case thinking
        case speaking
        case failed(String)

        var isPresented: Bool { self != .idle }
        var inCall: Bool {
            switch self {
            case .listening, .thinking, .speaking: return true
            default: return false
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var isMuted = false
    /// What the user said last.
    private(set) var heard = ""
    /// Obvee's last reply, written.
    private(set) var reply = ""
    /// What Obvee is doing right now ("Checking your calendar").
    private(set) var status: String?
    /// Obvee asked a yes/no question about an action.
    private(set) var awaitingConfirmation = false
    /// The user is talking right now (drives the orb).
    private(set) var userSpeaking = false
    /// Smoothed loudness 0…1: the user's while listening, Obvee's while speaking.
    private(set) var level: Float = 0
    private(set) var callStartedAt: Date?

    var needsVoiceConsent = false

    private let sessionManager: WatchSessionManager
    private let flowAPI: FlowAPI

    @ObservationIgnored private var capture: FlowAudioCapture?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var idleHangUp: Task<Void, Never>?
    @ObservationIgnored private var speakingPulse: Task<Void, Never>?
    @ObservationIgnored private var microphone: MicrophoneArbiter.Lease?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var conversationId: String?
    @ObservationIgnored private var pendingConfirmation: String?

    // Turn detection
    @ObservationIgnored private var preRoll = Data()
    @ObservationIgnored private var utterance = Data()
    @ObservationIgnored private var speechBytes = 0
    @ObservationIgnored private var silenceBytes = 0
    @ObservationIgnored private var hasSpeech = false

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var speechQueue = 0
    @ObservationIgnored private var speechFinished: CheckedContinuation<Void, Never>?

    nonisolated private static let sampleRate = 8_000
    nonisolated private static let bytesPerSecond = sampleRate * 2
    private static let speechThreshold: Float = 0.30
    /// Pause that ends a turn. Long enough for a breath mid-sentence.
    private static let endOfTurnSeconds = 0.85
    /// Speech needed before a pause counts as a turn (ignores coughs, taps).
    private static let minSpeechSeconds = 0.30
    private static let preRollSeconds = 0.30
    private static let maxTurnSeconds = 30.0
    /// Hang up after this long with nobody talking.
    private static let idleHangUpAfter: Duration = .seconds(45)

    init(sessionManager: WatchSessionManager) {
        self.sessionManager = sessionManager
        self.flowAPI = FlowAPI(client: sessionManager.apiClient)
        super.init()
        synthesizer.delegate = self
        // The synthesizer runs its own playback session; the app's session is
        // the microphone's, and it's off whenever Obvee speaks.
        synthesizer.usesApplicationAudioSession = false
    }

    // MARK: - Call

    func startCall() async {
        guard !phase.inCall else { return }
        guard sessionManager.isSignedIn else {
            fail("Sign in on Collabute for iPhone first.")
            return
        }
        guard VoiceConsent.shared.isGranted else {
            needsVoiceConsent = true
            return
        }
        guard await microphoneAllowed() else {
            fail("Allow Microphone access in Watch Settings.")
            return
        }
        do {
            microphone = try MicrophoneArbiter.shared.acquire(.obvee) { [weak self] in
                self?.endCall()
            }
        } catch {
            fail(error.localizedDescription)
            return
        }
        generation += 1
        conversationId = nil
        pendingConfirmation = nil
        awaitingConfirmation = false
        heard = ""
        reply = ""
        status = nil
        isMuted = false
        callStartedAt = .now
        Task { _ = await sessionManager.validAccessToken() }
        WKInterfaceDevice.current().play(.start)
        listen()
    }

    func endCall() {
        generation += 1
        stopListening()
        turnTask?.cancel()
        turnTask = nil
        idleHangUp?.cancel()
        idleHangUp = nil
        stopSpeaking()
        releaseMicrophone()
        if phase.inCall { WKInterfaceDevice.current().play(.stop) }
        phase = .idle
        userSpeaking = false
        level = 0
        callStartedAt = nil
    }

    func dismissFailure() {
        if case .failed = phase { phase = .idle }
    }

    func toggleMute() {
        guard phase.inCall else { return }
        isMuted.toggle()
        WKInterfaceDevice.current().play(.click)
        if isMuted {
            if phase == .listening { stopListening() }
            userSpeaking = false
            level = 0
        } else if phase == .listening {
            listen()
        }
    }

    /// Tap while Obvee talks or thinks: cut it off and listen.
    func interrupt() {
        guard phase == .speaking || phase == .thinking else { return }
        generation += 1
        turnTask?.cancel()
        turnTask = nil
        stopSpeaking()
        WKInterfaceDevice.current().play(.click)
        listen()
    }

    /// Answers a pending yes/no from the buttons.
    func answer(_ approve: Bool) {
        guard awaitingConfirmation, let pendingId = pendingConfirmation else { return }
        generation += 1
        stopListening()
        stopSpeaking()
        runTurn(generation: generation) { [weak self] gen in
            await self?.confirm(pendingId: pendingId, approve: approve, generation: gen)
        }
    }

    // MARK: - Listening

    private func listen() {
        phase = .listening
        status = nil
        resetTurn()
        armIdleHangUp()
        guard !isMuted else { return }
        let cap = FlowAudioCapture(sampleRate: Self.sampleRate)
        cap.onLost = { [weak self] in
            Task { @MainActor in self?.fail("The microphone stopped. Try again.") }
        }
        do {
            try cap.start()
        } catch {
            obveeLog.error("obvee mic start failed: \(error.localizedDescription, privacy: .public)")
            fail("Couldn't start the Watch microphone.")
            return
        }
        capture = cap
        let stream = cap.chunks
        let gen = generation
        pump = Task { [weak self] in
            for await chunk in stream {
                guard let self, gen == self.generation else { return }
                self.ingest(chunk)
            }
        }
    }

    private func stopListening() {
        capture?.stop()
        capture = nil
        pump?.cancel()
        pump = nil
    }

    private func resetTurn() {
        preRoll = Data()
        utterance = Data()
        speechBytes = 0
        silenceBytes = 0
        hasSpeech = false
        userSpeaking = false
    }

    private func ingest(_ chunk: Data) {
        guard phase == .listening, !chunk.isEmpty else { return }
        let loudness = FlowTakeSegmenter.loudness(of: chunk)
        level = max(loudness, level * 0.7)
        let loud = loudness >= Self.speechThreshold

        if !hasSpeech {
            preRoll.append(chunk)
            let maxPreRoll = Int(Self.preRollSeconds * Double(Self.bytesPerSecond)) & ~1
            if preRoll.count > maxPreRoll { preRoll = preRoll.suffix(maxPreRoll) }
            guard loud else { return }
            hasSpeech = true
            userSpeaking = true
            idleHangUp?.cancel()
            utterance = preRoll
            preRoll = Data()
            speechBytes = chunk.count
            silenceBytes = 0
            return
        }

        utterance.append(chunk)
        if loud {
            speechBytes += chunk.count
            silenceBytes = 0
            userSpeaking = true
        } else {
            silenceBytes += chunk.count
            if Double(silenceBytes) > 0.25 * Double(Self.bytesPerSecond) { userSpeaking = false }
        }

        let paused = Double(silenceBytes) >= Self.endOfTurnSeconds * Double(Self.bytesPerSecond)
        let tooLong = Double(utterance.count) >= Self.maxTurnSeconds * Double(Self.bytesPerSecond)
        guard paused || tooLong else { return }

        if Double(speechBytes) < Self.minSpeechSeconds * Double(Self.bytesPerSecond) {
            // A click or a cough: keep listening.
            resetTurn()
            armIdleHangUp()
            return
        }
        // Trim most of the trailing silence; keep a little so the last word isn't clipped.
        let keepSilence = min(silenceBytes, Self.bytesPerSecond / 5) & ~1
        let audio = utterance.prefix(utterance.count - silenceBytes + keepSilence)
        endTurn(audio: Data(audio))
    }

    private func armIdleHangUp() {
        idleHangUp?.cancel()
        let gen = generation
        idleHangUp = Task { [weak self] in
            try? await Task.sleep(for: Self.idleHangUpAfter)
            guard let self, !Task.isCancelled, gen == self.generation, self.phase == .listening, !self.hasSpeech else { return }
            obveeLog.info("obvee call idle; hanging up")
            self.endCall()
        }
    }

    // MARK: - Turn

    private func endTurn(audio: Data) {
        stopListening()
        idleHangUp?.cancel()
        userSpeaking = false
        level = 0
        phase = .thinking
        status = nil
        WKInterfaceDevice.current().play(.click)
        generation += 1
        runTurn(generation: generation) { [weak self] gen in
            await self?.handleTurn(audio: audio, generation: gen)
        }
    }

    private func runTurn(generation gen: Int, _ body: @escaping @MainActor (Int) async -> Void) {
        turnTask?.cancel()
        phase = .thinking
        turnTask = Task { @MainActor in
            await body(gen)
        }
    }

    private func handleTurn(audio: Data, generation gen: Int) async {
        let text: String
        do {
            text = try await Self.transcribe(audio, api: flowAPI)
        } catch {
            guard gen == generation else { return }
            obveeLog.error("obvee transcribe failed: \(error.localizedDescription, privacy: .public)")
            await say("I couldn't hear that. Try again.", generation: gen)
            return
        }
        guard gen == generation else { return }
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else {
            listen()
            return
        }
        heard = request

        if awaitingConfirmation, let pendingId = pendingConfirmation, let decision = Self.yesOrNo(request) {
            await confirm(pendingId: pendingId, approve: decision, generation: gen)
            return
        }
        awaitingConfirmation = false
        pendingConfirmation = nil
        await ask(request, generation: gen)
    }

    private func ask(_ request: String, generation gen: Int) async {
        reply = ""
        var spoken: String?
        var spokeAnswer = false
        do {
            for try await event in voiceTurn(request) {
                guard gen == generation else { return }
                switch event.type {
                case "conversation":
                    if let id = event.conversationId { conversationId = id }
                case "status":
                    if let text = event.text, !text.isEmpty { status = text }
                case "say":
                    // A short progress line while a long task runs.
                    if let line = event.text, !line.isEmpty, !spokeAnswer { speak(line) }
                case "answer":
                    // A plain answer: speak it now rather than wait for the card.
                    if let id = event.conversationId { conversationId = id }
                    if let text = event.text, !text.isEmpty {
                        reply = Self.plain(text)
                        if !spokeAnswer, let line = Self.firstSentences(text) {
                            spokeAnswer = true
                            status = nil
                            beginSpeaking(line)
                        }
                    }
                case "reply":
                    if let id = event.conversationId { conversationId = id }
                    if !spokeAnswer, let text = event.text, !text.isEmpty { reply = Self.plain(text) }
                    spoken = event.spoken
                    if let confirmation = event.confirmation {
                        pendingConfirmation = confirmation.pendingId
                        awaitingConfirmation = true
                    }
                case "error":
                    spoken = event.error ?? "That didn't work."
                default:
                    continue
                }
            }
        } catch {
            guard gen == generation else { return }
            obveeLog.error("obvee turn failed: \(error.localizedDescription, privacy: .public)")
            if spokeAnswer {
                await finishSpeaking(generation: gen)
                return
            }
            if case WatchObveeError.plan = error {
                await say("You're out of Obvee minutes, or your plan doesn't include Obvee.", generation: gen, thenListen: false)
                return
            }
            await say("I couldn't reach Collabute. Try again.", generation: gen)
            return
        }
        guard gen == generation else { return }
        status = nil
        if spokeAnswer {
            await finishSpeaking(generation: gen)
            return
        }
        let line = spoken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let toSay = (line?.isEmpty == false ? line : nil) ?? Self.firstSentences(reply)
        if reply.isEmpty, let toSay { reply = toSay }
        await say(toSay ?? "Done.", generation: gen)
    }

    private func confirm(pendingId: String, approve: Bool, generation gen: Int) async {
        awaitingConfirmation = false
        pendingConfirmation = nil
        status = approve ? "Doing it" : nil
        struct Body: Encodable, Sendable {
            let pendingId: String
            let confirmed: Bool
            let letterShown = false
        }
        struct Result: Decodable, Sendable {
            struct Continuation: Decodable, Sendable { let message: String? }
            let success: Bool
            let error: String?
            let continuation: Continuation?
        }
        let line: String
        do {
            let result: Result = try await sessionManager.apiClient.post(
                "/api/chat/confirm-action",
                body: Body(pendingId: pendingId, confirmed: approve)
            )
            if !approve {
                line = "Okay, I won't."
            } else if result.success {
                line = result.continuation?.message.flatMap(Self.firstSentences) ?? "Done."
            } else {
                line = result.error ?? "That didn't work."
            }
        } catch {
            line = "I couldn't reach Collabute. Try again."
        }
        guard gen == generation else { return }
        status = nil
        reply = line
        await say(line, generation: gen)
    }

    // MARK: - Speaking

    private func say(_ text: String, generation gen: Int, thenListen: Bool = true) async {
        guard gen == generation else { return }
        if reply.isEmpty { reply = text }
        beginSpeaking(text)
        await finishSpeaking(generation: gen, thenListen: thenListen)
    }

    private func beginSpeaking(_ text: String) {
        phase = .speaking
        startSpeakingPulse()
        speak(text)
    }

    /// Waits for Obvee to finish talking, then listens again (or hangs up).
    private func finishSpeaking(generation gen: Int, thenListen: Bool = true) async {
        await waitForSpeech()
        speakingPulse?.cancel()
        guard gen == generation, phase == .speaking else { return }
        level = 0
        if thenListen {
            WKInterfaceDevice.current().play(.start)
            listen()
        } else {
            endCall()
        }
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        utterance.prefersAssistiveTechnologySettings = false
        speechQueue += 1
        synthesizer.speak(utterance)
    }

    private func waitForSpeech() async {
        guard speechQueue > 0 else { return }
        await withCheckedContinuation { continuation in
            speechFinished = continuation
        }
    }

    private func stopSpeaking() {
        speakingPulse?.cancel()
        speechQueue = 0
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speechFinished?.resume()
        speechFinished = nil
    }

    fileprivate func utteranceEnded() {
        speechQueue = max(0, speechQueue - 1)
        guard speechQueue == 0 else { return }
        speechFinished?.resume()
        speechFinished = nil
    }

    /// The synthesizer gives no levels; a soft speech-like pulse keeps the orb alive.
    private func startSpeakingPulse() {
        speakingPulse?.cancel()
        speakingPulse = Task { [weak self] in
            var t = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                t += 0.08
                let wave = 0.5 + 0.5 * sin(t * 9) * sin(t * 2.3)
                self?.level = Float(0.25 + 0.45 * wave)
            }
        }
    }

    private static let voice: AVSpeechSynthesisVoice? = {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        return voices.first { $0.quality == .premium }
            ?? voices.first { $0.quality == .enhanced }
            ?? AVSpeechSynthesisVoice(language: language)
    }()

    // MARK: - Network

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

    struct TurnEvent: Decodable, Sendable {
        struct Confirmation: Decodable, Sendable { let pendingId: String }
        let type: String
        let conversationId: String?
        let text: String?
        let spoken: String?
        let error: String?
        let confirmation: Confirmation?
    }

    private struct TurnBody: Encodable, Sendable {
        let transcript: String
        let conversationId: String?
        let audioDurationMs = 0
        /// We speak the early `answer` ourselves, so a plain answer's reply
        /// skips the server's extra model call.
        let live = true
        let timezone = TimeZone.current.identifier
    }

    private func voiceTurn(_ request: String) -> AsyncThrowingStream<TurnEvent, Error> {
        let body = TurnBody(transcript: request, conversationId: conversationId)
        let session = sessionManager
        return Self.streamTurn(body: body) { await session.validAccessToken() }
    }

    private nonisolated static func streamTurn(
        body: TurnBody,
        tokenProvider: @escaping TokenProvider
    ) -> AsyncThrowingStream<TurnEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let httpBody = try JSONEncoder().encode(body)
                    let (bytes, http) = try await openAuthorizedStream(
                        session: .shared,
                        tokenProvider: tokenProvider,
                        unauthorizedHandler: nil
                    ) { token in
                        var urlRequest = URLRequest(url: CBEnvironment.apiURL.appending(path: "/api/chat/voice-turn"))
                        urlRequest.httpMethod = "POST"
                        urlRequest.timeoutInterval = 120
                        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                        urlRequest.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Collabute-Timezone")
                        urlRequest.httpBody = httpBody
                        return urlRequest
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        switch http.statusCode {
                        case 401: throw APIError.unauthorized
                        case 402, 403: throw WatchObveeError.plan
                        default: throw APIError.server(status: http.statusCode, message: "Voice turn failed")
                        }
                    }
                    var parser = WatchTurnEventParser()
                    for try await line in bytes.lines {
                        if let event = parser.feed(line) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Helpers

    private func fail(_ message: String) {
        endCall()
        WKInterfaceDevice.current().play(.failure)
        phase = .failed(message)
    }

    private func releaseMicrophone() {
        MicrophoneArbiter.shared.release(microphone)
        microphone = nil
    }

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// "yes", "yeah, send it", "no, don't" → a decision; anything else is a new request.
    nonisolated static func yesOrNo(_ text: String) -> Bool? {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        guard let first = words.first, words.count <= 6 else { return nil }
        let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "do", "send", "go", "confirm", "please", "absolutely", "correct"]
        let no: Set<String> = ["no", "nope", "nah", "don", "dont", "cancel", "stop", "wait", "never"]
        if no.contains(first) || words.contains("don") || words.contains("not") { return false }
        if yes.contains(first) { return true }
        return nil
    }

    /// Markdown off, for a small screen and a speech voice.
    nonisolated static func plain(_ text: String) -> String {
        var result = text
        for token in ["**", "__", "`", "### ", "## ", "# "] {
            result = result.replacingOccurrences(of: token, with: "")
        }
        result = result.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?m)^\s*[-*•]\s+"#, with: "", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first two sentences, at most ~220 characters, for speech.
    nonisolated static func firstSentences(_ text: String) -> String? {
        let clean = plain(text)
        guard !clean.isEmpty else { return nil }
        var sentences: [String] = []
        clean.enumerateSubstrings(in: clean.startIndex..., options: .bySentences) { sub, _, _, stop in
            if let sub { sentences.append(sub.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if sentences.count == 2 { stop = true }
        }
        let joined = sentences.joined(separator: " ")
        return String((joined.isEmpty ? clean : joined).prefix(220))
    }

    #if DEBUG
    /// Simulator screenshots: `CB_DEV_WATCH_OBVEE_STATE=listening|thinking|speaking|confirm|failed`.
    func applyDebugState(_ name: String) {
        callStartedAt = .now.addingTimeInterval(-42)
        heard = "What's on my calendar this afternoon?"
        switch name {
        case "listening": phase = .listening; userSpeaking = true; level = 0.6; heard = ""
        case "thinking": phase = .thinking; status = "Checking your calendar"
        case "speaking":
            phase = .speaking; level = 0.5
            reply = "You have two meetings: design review at 2 and a call with Sam at 4."
        case "confirm":
            phase = .listening; awaitingConfirmation = true
            reply = "I drafted a reply to Sam saying you'll join at 4. Should I send it?"
        default: phase = .failed("Allow Microphone access in Watch Settings.")
        }
    }
    #endif
}

extension WatchObveeController: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }
}

enum WatchObveeError: Error {
    case plan
}

/// `data:` lines of /api/chat/voice-turn, joined until they decode as one event.
struct WatchTurnEventParser {
    private var data = ""
    private let decoder = JSONDecoder()

    mutating func feed(_ line: String) -> WatchObveeController.TurnEvent? {
        if line.hasPrefix("data:") {
            data += (data.isEmpty ? "" : "\n") + line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let event = try? decoder.decode(WatchObveeController.TurnEvent.self, from: Data(data.utf8)) else { return nil }
            data = ""
            return event
        }
        if line.isEmpty { data = "" }
        return nil
    }
}
