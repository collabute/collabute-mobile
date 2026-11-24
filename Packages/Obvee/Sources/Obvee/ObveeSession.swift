import ActivityKit
import Audio
import AVFoundation
import FlowShared
import Foundation
import Networking
import Observation
import os
import UIKit

private let obveeLog = Logger(subsystem: "com.collabute.mobile", category: "obvee")

/// Obvee live: a speech-to-speech model (Grok Voice via the AI Gateway) holds
/// the conversation and hands real work to Flow's agent through tools. A port
/// of desktop's `flow-live-session.ts` and its tool handling in
/// `system-dictation.ts` (runLiveTool / runLiveTurn / liveAnswer).
@MainActor
@Observable
public final class ObveeSession {
    public enum Phase: Equatable, Sendable {
        case idle
        case connecting
        case listening
        case working
        case speaking
        case ended(String?)

        public var isLive: Bool {
            switch self {
            case .connecting, .listening, .working, .speaking: return true
            default: return false
            }
        }
    }

    public private(set) var phase: Phase = .idle
    /// What the user said this turn.
    public private(set) var heard = ""
    /// What Obvee is saying.
    public private(set) var said = ""
    public var level: Float { audio?.level ?? 0 }

    private let api: ObveeAPI
    private var audio: ObveeAudio?
    private var socket: URLSessionWebSocketTask?
    private var socketReady = false
    private var tasks: [Task<Void, Never>] = []

    // Turn state (desktop names in comments).
    private var currentResponse = ""
    private var droppedResponse = ""      // the reply the user cut off
    private var toolsRunning = 0
    private var asksRunning = 0
    private var endAfterSpeech = false
    private var heardUser = false
    private var lastActivityAt = Date()
    private var replyDone = false

    // Agent state across the session.
    private var conversationId: String?
    private var pendingConfirmation: String?
    @ObservationIgnored private var runningRequest: Task<ToolOutput, Never>?
    private var runningResponse = ""
    private var cancelledResponse = ""
    @ObservationIgnored private var queue: Task<Void, Never>?

    // Metering.
    private var sessionId = UUID().uuidString
    private var connectedAt: Date?
    private var meteredUntil: Date?
    private var meterSeq = 0

    private var activity: Activity<FlowActivityAttributes>?
    private var microphone: MicrophoneArbiter.Lease?

    private static let openWindow: TimeInterval = 12     // OPEN_WINDOW_MS
    private static let followUpWindow: TimeInterval = 30 // FOLLOW_UP_WINDOW_MS
    private static let goodbyeGrace: Duration = .seconds(4)
    private static let meterEvery: Duration = .seconds(30)

    public init(api: ObveeAPI) {
        self.api = api
        // An island left by a run iOS killed: nothing is live in a new process.
        Self.endStaleActivities()
    }

    private static func endStaleActivities() {
        for stale in Activity<FlowActivityAttributes>.activities where stale.attributes.isObvee {
            let handle = ActivityRef(stale)
            Task { await handle.activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: - Start / stop

    public func toggle() async {
        if phase.isLive { stop(reason: nil) } else { await start() }
    }

    /// True when the last start found the microphone blocked because the app
    /// was in the background. The Action Button then brings the app forward.
    public private(set) var blockedInBackground = false

    /// Runs after the microphone starts and before the session token is
    /// fetched: the app restores the login here, so a press of the Action
    /// Button reaches the microphone at once.
    public var beforeConnect: (@MainActor () async -> Void)?

    /// Stages and failures for the on-device diagnostics log, never what was said.
    public var diagnostics: (@MainActor (String) -> Void)?

    public func start() async {
        guard !phase.isLive else { return }
        blockedInBackground = false
        diagnostics?("obvee start: app state \(UIApplication.shared.applicationState.rawValue)")
        let consent = await VoiceConsent.shared.request()
        guard !phase.isLive else { return }
        guard consent == .granted else {
            diagnostics?("obvee start: voice consent \(consent)")
            // In the background the intent opens Collabute and asks there.
            blockedInBackground = consent == .needsForeground
            return
        }
        phase = .connecting
        heard = ""
        said = ""
        resetTurnState()
        startActivity()

        let allowed = await microphoneAllowed()
        // Ended while iOS was asking: don't open the mic now.
        guard phase == .connecting else { return }
        guard allowed else {
            end(ObveeError.microphoneDenied.localizedDescription)
            return
        }

        do {
            microphone = try MicrophoneArbiter.shared.acquire(.obvee) { [weak self] in
                self?.microphone = nil
                self?.end("Obvee stopped because the microphone was needed for something else.")
            }
        } catch {
            end(error.localizedDescription)
            return
        }

        let audio = ObveeAudio()
        audio.onLost = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase.isLive else { return }
                self.end("Obvee was interrupted.")
            }
        }
        do {
            try audio.start()
        } catch {
            diagnostics?("obvee mic start failed: \((error as NSError).code), app state \(UIApplication.shared.applicationState.rawValue)")
            if UIApplication.shared.applicationState != .active {
                blockedInBackground = true
                end(nil)
                return
            }
            end("The microphone isn't available right now.")
            return
        }
        self.audio = audio
        await beforeConnect?()

        let token: ObveeAPI.SessionToken
        do {
            token = try await api.sessionToken()
        } catch let error as APIError {
            diagnostics?("obvee token failed: \(error)")
            switch error {
            case .server(let status, _) where status == 402: end(ObveeError.minutesOrPlan.localizedDescription)
            case .forbidden: end(ObveeError.minutesOrPlan.localizedDescription)
            case .invalidURL: end(ObveeError.connectionFailed.localizedDescription)
            default: end(error.userMessage)
            }
            return
        } catch {
            diagnostics?("obvee token failed: \((error as NSError).domain) \((error as NSError).code)")
            end(ObveeError.connectionFailed.localizedDescription)
            return
        }
        guard phase.isLive else { return }
        // The mic and the arbiter lease are already held: never leave them
        // waiting on a socket that can't open.
        guard let url = URL(string: token.url) else {
            end(ObveeError.connectionFailed.localizedDescription)
            return
        }
        sessionId = token.sessionId ?? sessionId
        obveeLog.info("obvee: token for \(token.model ?? "?", privacy: .public)")

        let socket = URLSession.shared.webSocketTask(with: url, protocols: ["ai-gateway-realtime.v1", "ai-gateway-auth.\(token.token)"])
        self.socket = socket
        socket.resume()
        sendSessionUpdate(voice: token.voice)
        socketReady = true
        connectedAt = .now
        meteredUntil = .now
        phase = .listening
        lastActivityAt = .now
        updateActivity(.listening, text: "")
        diagnostics?("obvee listening")

        tasks.append(Task { [weak self] in await self?.receiveLoop(socket) })
        #if DEBUG
        // CB_DEV_OBVEE_SAY="question": sent as the user's first turn, in text
        // (simulator checks without a voice).
        if let text = ProcessInfo.processInfo.environment["CB_DEV_OBVEE_SAY"] {
            tasks.append(Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.send(["type": "conversation-item-create", "item": ["type": "text-message", "role": "user", "text": text]])
                self?.send(["type": "response-create"])
                obveeLog.info("obvee: sent debug text turn")
            })
        }
        #endif
        tasks.append(Task { [weak self] in
            for await frame in audio.frames {
                guard let self else { return }
                self.send(["type": "input-audio-append", "audio": frame.base64EncodedString()])
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.checkIdle()
            }
        })
        tasks.append(Task { [weak self] in
            while true {
                do { try await Task.sleep(for: Self.meterEvery) } catch { return }
                await self?.meter()
            }
        })
    }

    /// Sign-out: ends any conversation and forgets what was heard and said
    /// and which conversation the next turn would continue.
    public func reset() {
        if phase.isLive { end(nil) }
        heard = ""
        said = ""
        conversationId = nil
        runningResponse = ""
        cancelledResponse = ""
        blockedInBackground = false
        resetTurnState()
        phase = .idle
    }

    /// Ends the conversation now.
    public func stop(reason: String?) {
        guard phase.isLive else {
            // The island's End on a run iOS killed: just close it.
            if activity == nil { Self.endStaleActivities() }
            return
        }
        end(reason)
    }

    private func end(_ reason: String?) {
        diagnostics?("obvee end: \(reason ?? "done")")
        let wasLive = socket != nil
        tasks.forEach { $0.cancel() }
        tasks = []
        runningRequest?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        socketReady = false
        audio?.stop()
        audio = nil
        MicrophoneArbiter.shared.release(microphone)
        microphone = nil
        phase = .ended(reason)
        endActivity(reason)
        // Detached: end() can run inside a task it just cancelled.
        if wasLive { Task.detached { [weak self] in await self?.meter(final: true) } }
    }

    private func resetTurnState() {
        currentResponse = ""
        droppedResponse = ""
        toolsRunning = 0
        asksRunning = 0
        endAfterSpeech = false
        heardUser = false
        replyDone = false
        pendingConfirmation = nil
        meterSeq = 0
        sessionId = UUID().uuidString
    }

    // MARK: - Socket

    private func sendSessionUpdate(voice: String?) {
        var config: [String: Any] = [
            "instructions": Self.instructions(),
            "outputModalities": ["audio"],
            "inputAudioFormat": ["type": "audio/pcm", "rate": Int(ObveeAudio.inputRate)],
            "outputAudioFormat": ["type": "audio/pcm", "rate": Int(ObveeAudio.outputRate)],
            "inputAudioTranscription": [String: Any](),
            "outputAudioTranscription": [String: Any](),
            "turnDetection": ["type": "server-vad"],
            "tools": Self.tools,
        ]
        if let voice, !voice.isEmpty { config["voice"] = voice }
        send(["type": "session-update", "config": config])
    }

    private func send(_ event: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: event),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { error in
            if let error { obveeLog.error("obvee send failed: \((error as NSError).code, privacy: .public)") }
        }
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await socket.receive()
            } catch {
                if phase.isLive, self.socket === socket {
                    obveeLog.error("obvee socket closed: \(socket.closeCode.rawValue, privacy: .public)")
                    diagnostics?("obvee socket closed: \(socket.closeCode.rawValue)")
                    end("Obvee disconnected.")
                }
                return
            }
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let d): data = d
            @unknown default: continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let list = json as? [[String: Any]] {
                list.forEach(handle)
            } else if let event = json as? [String: Any] {
                handle(event)
            }
        }
    }

    // MARK: - Events (desktop onServerEvent)

    private func handle(_ event: [String: Any]) {
        guard phase.isLive, let type = event["type"] as? String else { return }
        if type != "audio-delta", type != "audio-transcript-delta" {
            let since = connectedAt.map { Int(Date.now.timeIntervalSince($0) * 1000) } ?? 0
            obveeLog.info("obvee +\(since, privacy: .public)ms event \(type, privacy: .public) \((event["name"] as? String) ?? "", privacy: .public)")
        }
        let responseId = event["responseId"] as? String ?? ""
        switch type {
        case "speech-started":
            if audio?.isPlaying == true { bargeIn() }
            heardUser = true
            lastActivityAt = .now
        case "input-transcription-completed":
            let text = (event["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            heardUser = true
            lastActivityAt = .now
            heard = text
            if phase != .working { phase = .listening }
            updateActivity(.listening, text: text)
        case "response-created":
            currentResponse = responseId
            replyDone = false
        case "audio-delta":
            if !responseId.isEmpty, responseId == droppedResponse { return }
            currentResponse = responseId.isEmpty ? currentResponse : responseId
            if phase != .speaking {
                said = ""
                phase = .speaking
            }
            if let delta = event["delta"] as? String, let pcm = Data(base64Encoded: delta) {
                audio?.play(pcm)
            }
            lastActivityAt = .now
        case "audio-transcript-delta":
            if !responseId.isEmpty, responseId == droppedResponse { return }
            said += event["delta"] as? String ?? ""
            updateActivity(.copied, text: said)
        case "audio-done", "response-done":
            if !responseId.isEmpty, responseId == droppedResponse { return }
            obveeLog.info("obvee \(type, privacy: .public): \(self.audio?.debugState ?? "", privacy: .public)")
            replyDone = true
            if audio?.isPlaying != true { playbackDrained() }
        case "function-call-arguments-done":
            let callId = event["callId"] as? String ?? ""
            let name = event["name"] as? String ?? ""
            let args = (event["arguments"] as? String).flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            Task { await runTool(callId: callId, name: name, args: args, responseId: responseId) }
        case "error":
            obveeLog.error("obvee model error: \(event["code"] as? String ?? "", privacy: .public) \(String((event["message"] as? String ?? "").prefix(200)), privacy: .public)")
        default:
            break
        }
    }

    private func bargeIn() {
        droppedResponse = currentResponse
        audio?.stopPlayback()
        said = ""
        endAfterSpeech = false
        lastActivityAt = .now
        phase = asksRunning > 0 ? .working : .listening
    }

    private func playbackDrained() {
        guard phase.isLive, replyDone, audio?.isPlaying != true else { return }
        lastActivityAt = .now
        if endAfterSpeech {
            end(nil)
            return
        }
        phase = asksRunning > 0 ? .working : .listening
        updateActivity(asksRunning > 0 ? .finishing : .listening, text: said)
    }

    private func checkIdle() {
        // A reply that has finished playing hands the floor back.
        if phase == .speaking, replyDone, audio?.isPlaying != true { playbackDrained() }
        guard phase.isLive, phase != .connecting, audio?.isPlaying != true, toolsRunning == 0 else { return }
        let window = heardUser ? Self.followUpWindow : Self.openWindow
        if Date.now.timeIntervalSince(lastActivityAt) > window { end(nil) }
    }

    // MARK: - Tools (desktop runLiveTool)

    private func runTool(callId: String, name: String, args: [String: Any], responseId: String) async {
        if name == "end_conversation" {
            endAfterSpeech = true
            reply(callId: callId, name: name, output: ["ok": true], respond: false)
            try? await Task.sleep(for: Self.goodbyeGrace)
            if phase.isLive, audio?.isPlaying != true { end(nil) }
            return
        }
        toolsRunning += 1
        let ask = name == "ask_flow"
        if ask {
            asksRunning += 1
            phase = .working
            updateActivity(.finishing, text: heard)
        }
        let output: [String: Any]
        if name == "cancel_request" {
            // Stopping must not wait behind the request it stops.
            output = cancelRunningRequest()
        } else {
            let request = (args["request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let approve = args["approve"] as? Bool == true
            output = await queued { [weak self] in
                guard let self else { return ToolOutput(["error": "The conversation has ended."]) }
                switch name {
                case "ask_flow":
                    if request.isEmpty { return ToolOutput(["error": "No request given."]) }
                    if !responseId.isEmpty, responseId == self.cancelledResponse { return ToolOutput(["error": "Cancelled."]) }
                    return await self.ask(request, responseId: responseId)
                case "answer_flow":
                    return ToolOutput(await self.answer(approve: approve))
                default:
                    return ToolOutput(["error": "Unknown tool \(name)"])
                }
            }
        }
        toolsRunning -= 1
        lastActivityAt = .now
        if ask { asksRunning -= 1 }
        if asksRunning == 0, phase == .working { phase = .listening }
        obveeLog.info("obvee tool \(name, privacy: .public) -> \(output.keys.sorted().joined(separator: ","), privacy: .public)")
        // A request split into several calls gets one answer, after the last.
        reply(callId: callId, name: name, output: output, respond: toolsRunning == 0)
    }

    /// Runs ask/answer one at a time, like desktop's liveQueue.
    private func queued(_ work: @escaping @MainActor () async -> ToolOutput) async -> [String: Any] {
        let previous = queue
        let task = Task { @MainActor () -> ToolOutput in
            await previous?.value
            return await work()
        }
        queue = Task { _ = await task.value }
        return await task.value.value
    }

    private func reply(callId: String, name: String, output: [String: Any], respond: Bool) {
        let text = (try? JSONSerialization.data(withJSONObject: output)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        send(["type": "conversation-item-create", "item": ["type": "function-call-output", "callId": callId, "name": name, "output": text]])
        if respond { send(["type": "response-create"]) }
    }

    /// One request to Flow's agent (desktop runLiveTurn). A plain answer goes
    /// back as soon as `answer` arrives; a reply needing a yes says so.
    private func ask(_ request: String, responseId: String) async -> ToolOutput {
        pendingConfirmation = nil
        runningResponse = responseId
        let api = self.api
        let conversationId = self.conversationId
        let task = Task { @MainActor [weak self] () -> ToolOutput in
            do {
                for try await event in api.voiceTurn(request, conversationId: conversationId) {
                    if Task.isCancelled { return ToolOutput(["error": "Cancelled."]) }
                    switch event.type {
                    case "answer":
                        if let id = event.conversationId { self?.conversationId = id }
                        return ToolOutput(["answer": String((event.text ?? "").prefix(2_000))])
                    case "reply":
                        if let id = event.conversationId { self?.conversationId = id }
                        var output: [String: Any] = [
                            "say": event.spoken ?? "",
                            "details": String((event.text ?? "").prefix(2_000)),
                        ]
                        if let confirmation = event.confirmation {
                            self?.pendingConfirmation = confirmation.pendingId
                            output["needs_yes_or_no"] = true
                        }
                        return ToolOutput(output)
                    case "error":
                        return ToolOutput(["error": event.error ?? "That didn't work."])
                    default:
                        continue
                    }
                }
                return ToolOutput(["error": "Collabute didn't answer."])
            } catch is CancellationError {
                return ToolOutput(["error": "Cancelled."])
            } catch ObveeError.minutesOrPlan {
                return ToolOutput(["error": "The user is out of Obvee minutes or their plan doesn't include Obvee. Tell them briefly."])
            } catch {
                return ToolOutput(Task.isCancelled ? ["error": "Cancelled."] : ["error": "Couldn't reach Collabute."])
            }
        }
        runningRequest = task
        let result = await task.value
        if runningRequest == task { runningRequest = nil }
        return result
    }

    /// "Never mind": stop the running request only (desktop cancelLiveRequest).
    private func cancelRunningRequest() -> [String: Any] {
        guard let running = runningRequest else {
            return ["stopped": false, "note": "Nothing was running."]
        }
        cancelledResponse = runningResponse
        running.cancel()
        runningRequest = nil
        return ["stopped": true, "note": "Stopped where it was. Say it's stopped; don't promise that nothing at all happened."]
    }

    /// The user's yes or no to what the agent asked (desktop liveAnswer).
    private func answer(approve: Bool) async -> [String: Any] {
        guard let pendingId = pendingConfirmation else {
            return ["error": "There's nothing waiting on a yes or no."]
        }
        pendingConfirmation = nil
        do {
            let result = try await api.confirm(pendingId: pendingId, approve: approve)
            if !approve { return ["result": "Cancelled. Nothing was done."] }
            if result.success, result.continuation?.state ?? "succeeded" == "succeeded" {
                return ["result": "Done, it went through."]
            }
            if result.continuation?.state == "in_progress" {
                return ["result": "Not confirmed. It may or may not have gone through. Don't try again; ask the user to check."]
            }
            return ["error": result.error ?? result.continuation?.message ?? "That didn't go through."]
        } catch {
            return ["error": "That didn't go through."]
        }
    }

    // MARK: - Metering (30 s reports, at most 60 s each)

    private func meter(final: Bool = false) async {
        guard let from = meteredUntil else { return }
        // A cancelled task's request would be cancelled too; the final report counts these seconds.
        if Task.isCancelled, !final { return }
        let now = Date.now
        let seconds = Int(now.timeIntervalSince(from).rounded())
        guard seconds > 0 || final else { return }
        meteredUntil = now
        guard seconds > 0 else { return }
        let seq = meterSeq
        if let result = await api.reportUsage(sessionId: sessionId, seq: seq, seconds: seconds) {
            obveeLog.info("obvee usage reported: \(seconds, privacy: .public)s seq \(seq, privacy: .public)")
            meterSeq = seq + 1
            let exhausted = result.exhausted == true || result.allowed == false || (result.remainingSeconds.map { $0 <= 0 } ?? false)
            if exhausted, phase.isLive { end(ObveeError.minutesOrPlan.localizedDescription) }
        } else {
            obveeLog.error("obvee usage report failed (\(seconds, privacy: .public)s)")
            // Not counted: the next report carries these seconds too.
            meteredUntil = from
        }
    }

    // MARK: - Live Activity

    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = FlowActivityAttributes.ContentState(phase: .listening, text: "", startedAt: .now)
        activity = try? Activity.request(attributes: FlowActivityAttributes(agent: "obvee"), content: .init(state: state, staleDate: nil), pushType: nil)
    }

    private func updateActivity(_ phase: FlowActivityAttributes.ContentState.Phase, text: String) {
        guard let activity else { return }
        let handle = ActivityRef(activity)
        let state = FlowActivityAttributes.ContentState(phase: phase, text: String(text.suffix(160)), startedAt: connectedAt ?? .now)
        Task { await handle.activity.update(.init(state: state, staleDate: nil)) }
    }

    private func endActivity(_ reason: String?) {
        guard let activity else { return }
        self.activity = nil
        let handle = ActivityRef(activity)
        let state = FlowActivityAttributes.ContentState(phase: .failed, text: reason ?? "", startedAt: connectedAt ?? .now)
        Task { await handle.activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + 3)) }
    }

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: - Prompt and tools (desktop flowLiveInstructions / FLOW_LIVE_TOOLS)

    static func instructions(now: Date = .now) -> String {
        let when = now.formatted(.dateTime.weekday(.wide).month(.wide).day().year().hour().minute()) + " (\(TimeZone.current.identifier))"
        return """
        You are Obvee, the voice of Collabute: a warm, quick personal assistant for work. You talk with the user out loud. If they ask your name, you're Obvee.

        How you talk:
        - Like a person on a call: short, natural sentences with contractions. A small "mm", "okay" or "hmm" to start is fine. Never robotic openers like "Certainly!" or "As an AI".
        - One to three sentences unless they ask for more. No lists, no markdown, never read out URLs or IDs.
        - Speak the language the user speaks, and switch when they switch. If you can't tell, use English.

        How you work:
        - Anything about the user's own world or that does something (calendar, email, messages, tasks, docs, meetings, contacts, apps, files, reminders, jobs, the web) goes through ask_flow. Never guess or invent their data.
        - Before calling ask_flow, say a very short filler in their language ("Mm, let me check."), then call it. Don't talk again until it answers, unless the user speaks to you.
        - If they say never mind, stop or cancel while ask_flow works, call cancel_request first, then any new request they made, then say it's stopped.
        - When ask_flow gives `say`, say that line almost word for word (translated if they're speaking another language). When it gives `answer`, tell the result in one to three short sentences. Either way keep names, numbers, dates and times exactly as given, and don't add facts it didn't give.
        - If ask_flow says it needs a yes or no (sending a message, posting, booking…), ask exactly that. When they answer, call answer_flow with their answer. A yes or no always goes to answer_flow, never into a new ask_flow request. Never decide for them.
        - Never say something was sent, posted, booked, done or prepared unless ask_flow or answer_flow said so. If it didn't happen, say what's missing.
        - Small talk and general questions you can answer yourself, briefly.
        - When they say bye or that they're done, say a short goodbye and call end_conversation.

        It is \(when).
        """
    }

    static let tools: [[String: Any]] = [
        [
            "type": "function",
            "name": "ask_flow",
            "description": "Does anything that needs the user's own world or an action: their calendar, email, messages, tasks, documents, meetings, contacts, connected apps, files, reminders, background jobs, or work on the web. Returns `say` (the line to say) or `answer` (the full answer to tell briefly), or `error`.",
            "parameters": [
                "type": "object",
                "properties": [
                    "request": [
                        "type": "string",
                        "description": "The user's request in full, in their own words and language, with any details from earlier in the conversation it depends on.",
                    ],
                ],
                "required": ["request"],
            ],
        ],
        [
            "type": "function",
            "name": "answer_flow",
            "description": "Passes on the user's yes or no when ask_flow said it needs one (send this email? book it? connect an app?). Only after the user has actually answered.",
            "parameters": [
                "type": "object",
                "properties": ["approve": ["type": "boolean", "description": "true when the user said yes, false for no."]],
                "required": ["approve"],
            ],
        ],
        [
            "type": "function",
            "name": "cancel_request",
            "description": "Stops the request ask_flow is still working on. Use when, while you wait on it, the user says never mind, stop, cancel that, or asks for something else instead.",
            "parameters": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "type": "function",
            "name": "end_conversation",
            "description": "Ends the voice conversation, after you've said a short goodbye. Use when the user says bye, thanks that's all, or that they're done.",
            "parameters": ["type": "object", "properties": [String: Any]()],
        ],
    ]
}

/// A tool's JSON output, carried across tasks.
struct ToolOutput: @unchecked Sendable {
    let value: [String: Any]
    init(_ value: [String: Any]) { self.value = value }
}

/// Carries a (thread-safe) Activity into a task.
private struct ActivityRef: @unchecked Sendable {
    let activity: Activity<FlowActivityAttributes>
    init(_ activity: Activity<FlowActivityAttributes>) { self.activity = activity }
}
