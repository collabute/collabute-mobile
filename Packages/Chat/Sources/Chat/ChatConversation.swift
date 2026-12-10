import Foundation
import Networking
import Observation
import os
import UIKit

private let chatLog = Logger(subsystem: "com.collabute.mobile", category: "chat")

/// One chat thread, Home or a meeting's Q&A, speaking desktop's protocol:
/// stream a turn, fold the events into the last assistant message, resolve
/// approval cards through `/api/chat/confirm-action`.
@MainActor
@Observable
public final class ChatConversation {
    public let scope: ChatScope
    public private(set) var messages: [ChatMessage] = []
    public private(set) var conversationId: String?
    public private(set) var followUps: [String] = []
    public private(set) var isStreaming = false
    public private(set) var isLoadingHistory = false
    public private(set) var sessions: [ChatSessionSummary] = []
    /// A failure outside a turn (history, rename, delete) to show once.
    public var notice: String?
    /// For meeting chat: the brief, sent as context like desktop does.
    public var meetingContext: String?

    private let client: ChatClient
    private let api: ChatAPI
    private var streamTask: Task<Void, Never>?
    /// Identifies the running turn, so a cancelled turn that is still
    /// unwinding can't finish (or fail) the one that replaced it.
    private var turn = UUID()
    private var lastTurnBody: TurnBody?
    private var pendingText = ""
    private var pendingReasoning = ""
    private var flushTask: Task<Void, Never>?
    /// The last turn was cut off mid-answer; the server may still have
    /// finished it.
    private var turnWasCutOff = false
    private var backgroundTask: BackgroundTaskLease?
    /// Recently opened conversations, shown at once while they revalidate.
    private var sessionCache: [String: [ChatMessage]] = [:]
    private var sessionCacheOrder: [String] = []
    private static let sessionCacheLimit = 8
    private var historyLoad = UUID()
    private var turnStarted = ContinuousClock.now
    private var sawFirstText = false

    /// Tokens are folded into the message at most this often, so a fast
    /// stream redraws the thread ~20 times a second instead of per token.
    static let flushInterval = Duration.milliseconds(50)

    public init(scope: ChatScope, client: ChatClient, api: ChatAPI) {
        self.scope = scope
        self.client = client
        self.api = api
    }

    public var currentTitle: String? {
        guard let conversationId else { return nil }
        return sessions.first { $0.id == conversationId }?.title
    }

    /// The last answer failed and can be asked again.
    public var canRetry: Bool {
        guard !isStreaming, lastTurnBody != nil, let last = messages.last else { return false }
        return last.role == .assistant && !last.isReceipt && last.error != nil
    }

    // MARK: - Sending

    public func send(_ text: String, attachments: [ChatAttachment] = [], mentions: [String] = []) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isStreaming, !trimmed.isEmpty || !attachments.isEmpty else { return }
        var user = ChatMessage(role: .user, text: trimmed)
        user.attachmentNames = attachments.map(\.filename)
        let history = historyForRequest()
        messages.append(user)
        startTurn(body: makeBody(text: trimmed, attachments: attachments, mentions: mentions, history: history, selection: nil))
    }

    /// Answer a "which one did you mean?" card.
    func select(pendingId: String, optionId: String, label: String) {
        guard !isStreaming else { return }
        messages.append(ChatMessage(role: .user, text: label))
        startTurn(body: makeBody(text: nil, attachments: [], mentions: [], history: historyForRequest(), selection: .init(pendingId: pendingId, optionId: optionId)))
    }

    /// Ask the failed turn again, with the same request in the conversation
    /// the first attempt may already have started.
    public func retry() {
        guard canRetry, let body = lastTurnBody else { return }
        messages.removeLast()
        startTurn(body: body.continuing(conversationId))
    }

    /// Stop the answer where it is. An answer with nothing in it yet is
    /// removed rather than shown as a failure.
    public func stop() {
        guard isStreaming else { return }
        streamTask?.cancel()
        streamTask = nil
        turn = UUID()
        flushPending()
        endBackgroundTime()
        isStreaming = false
        if let last = messages.last, last.role == .assistant, !last.isReceipt,
           last.text.isEmpty, last.cards.isEmpty, last.error == nil {
            messages.removeLast()
        } else {
            setLast { $0.isStreaming = false }
        }
    }

    private func startTurn(body: TurnBody) {
        // Cancel any in-flight history revalidation so it can't overwrite the
        // prompt and active assistant turn we're about to append.
        historyLoad = UUID()
        isLoadingHistory = false
        followUps = []
        lastTurnBody = body
        turnWasCutOff = false
        var assistant = ChatMessage(role: .assistant, text: "")
        assistant.isStreaming = true
        messages.append(assistant)
        isStreaming = true

        let path: String
        switch scope {
        case .home:
            path = "/api/chat/stream"
        case .meeting(let id):
            guard (try? validatePathId(id, name: "meetingId")) != nil else {
                finishTurn(error: APIError.invalidParameter("meetingId"))
                return
            }
            path = "/api/meetings/\(id)/qa/stream"
        }
        let stream: AsyncThrowingStream<ChatStreamEvent, Error>
        switch body {
        case .home(let request): stream = client.stream(path: path, body: request)
        case .meeting(let request): stream = client.stream(path: path, body: request)
        }

        let current = UUID()
        turn = current
        turnStarted = .now
        sawFirstText = false
        beginBackgroundTime()
        streamTask = Task { [weak self] in
            var failure: Error?
            do {
                for try await event in stream {
                    guard let self, self.turn == current else { return }
                    self.apply(event)
                }
            } catch {
                failure = error
            }
            guard let self, self.turn == current else { return }
            self.finishTurn(error: failure)
            if self.scope == .home { await self.refreshSessions() }
        }
    }

    private func finishTurn(error: Error?) {
        flushPending()
        endBackgroundTime()
        isStreaming = false
        streamTask = nil
        turnWasCutOff = error is ChatStreamError
        setLast { message in
            message.isStreaming = false
            if let error {
                message.error = Self.message(for: error)
            } else if message.text.isEmpty, message.cards.isEmpty, message.error == nil {
                message.error = "No answer came back. Try again."
            }
        }
    }

    nonisolated static func message(for error: Error) -> String {
        if let error = error as? ChatStreamError { return error.userMessage }
        return UserFacingError.message(for: error)
    }

    // MARK: - Events

    private func apply(_ event: ChatStreamEvent) {
        if event.type != "chunk", event.type != "reasoning" { flushPending() }
        logTiming(event)
        switch event.type {
        case "conversation_id":
            if let id = event.conversationId ?? event.content { conversationId = id }
        case "chunk":
            if let text = event.content { appendText(text) }
        case "reasoning":
            if let text = event.content { appendReasoning(text) }
        case "step":
            guard let step = event.step else { return }
            setLast { message in
                if let i = message.steps.firstIndex(where: { $0.id == step.id }) { message.steps[i] = step } else { message.steps.append(step) }
            }
        case "tool_call":
            guard let call = event.toolCall else { return }
            setLast { message in
                if !message.cards.contains(where: { $0.id == call.id }) {
                    message.cards.append(ChatToolCard(id: call.id, name: call.name))
                }
            }
        case "tool_result":
            guard let result = event.toolResult else { return }
            setLast { message in
                if let i = message.cards.firstIndex(where: { $0.id == result.id }) {
                    message.cards[i].result = result.result ?? .object([:])
                } else {
                    message.cards.append(ChatToolCard(id: result.id, name: result.name ?? "tool", result: result.result ?? .object([:])))
                }
                if let i = message.cards.firstIndex(where: { $0.id == result.id }), message.cards[i].needsConfirmation {
                    message.cards[i].confirmation = .pending
                }
            }
        case "artifact":
            guard let artifact = event.artifact, let id = artifact.toolCallId else { return }
            setLast { message in
                guard let i = message.cards.firstIndex(where: { $0.id == id }) else { return }
                message.cards[i].artifactId = artifact.artifactId ?? message.cards[i].artifactId
                message.cards[i].artifactTitle = artifact.title ?? message.cards[i].artifactTitle
                message.cards[i].artifactStatus = artifact.status ?? message.cards[i].artifactStatus
            }
        case "follow_up_suggestions":
            followUps = Array((event.suggestions ?? []).prefix(3))
        case "client_tool_call":
            setLast { $0.text += $0.text.isEmpty ? "" : "\n\n"; $0.text += "_This step needs Collabute on your Mac._" }
        case "done":
            if conversationId == nil, let id = event.content, id.hasPrefix("conv_") { conversationId = id }
        case "error":
            setLast { $0.error = String((event.error ?? event.content ?? "Something went wrong.").prefix(300)) }
        default:
            break
        }
    }

    private func appendText(_ text: String) {
        pendingText += text
        scheduleFlush()
    }

    private func appendReasoning(_ text: String) {
        pendingReasoning += text
        scheduleFlush()
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.flushInterval)
            guard !Task.isCancelled else { return }
            self?.flushPending()
        }
    }

    private func flushPending() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingText.isEmpty || !pendingReasoning.isEmpty else { return }
        let text = pendingText
        let reasoning = pendingReasoning
        pendingText = ""
        pendingReasoning = ""
        setLast { message in
            message.text += text
            message.reasoning += reasoning
        }
    }

    // MARK: - Background

    /// Ends the iOS background task on explicit release, expiration, or dealloc
    /// so a deallocated conversation never triggers the background watchdog.
    private final class BackgroundTaskLease {
        private final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var identifier: UIBackgroundTaskIdentifier = .invalid

            func set(_ id: UIBackgroundTaskIdentifier) {
                lock.withLock { identifier = id }
            }

            func end() {
                let id: UIBackgroundTaskIdentifier = lock.withLock {
                    let current = identifier
                    identifier = .invalid
                    return current
                }
                guard id != .invalid else { return }
                Task { @MainActor in
                    UIApplication.shared.endBackgroundTask(id)
                }
            }
        }

        private let state = State()

        @MainActor
        init(name: String) {
            let state = self.state
            let id = UIApplication.shared.beginBackgroundTask(withName: name) {
                state.end()
            }
            state.set(id)
        }

        func end() {
            state.end()
        }

        deinit {
            state.end()
        }
    }

    /// About 30 s of background time, so switching apps mid-answer doesn't
    /// suspend the process and drop the stream.
    private func beginBackgroundTime() {
        guard backgroundTask == nil else { return }
        backgroundTask = BackgroundTaskLease(name: "chat.turn")
    }

    private func endBackgroundTime() {
        backgroundTask?.end()
        backgroundTask = nil
    }

    /// Back in front after a turn was cut off: the server may have finished
    /// the answer. Show its stored copy instead of the error when it has one.
    public func recoverCutOffTurn() async {
        guard turnWasCutOff, !isStreaming else { return }
        let id = conversationId
        guard let stored = try? await storedMessages(),
              turnWasCutOff, !isStreaming, conversationId == id,
              let recovered = Self.recovered(local: messages, stored: stored) else { return }
        turnWasCutOff = false
        messages = recovered
        cacheCurrentSession()
    }

    /// The stored conversation when it holds an answer to every question
    /// asked here; nil when the cut-off answer never made it to the server.
    nonisolated static func recovered(local: [ChatMessage], stored: [ChatMessage]) -> [ChatMessage]? {
        let asked = local.filter { $0.role == .user }.count
        guard asked > 0, let last = stored.last, last.role == .assistant,
              !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              stored.filter({ $0.role == .user }).count >= asked else { return nil }
        return stored
    }

    private func storedMessages() async throws -> [ChatMessage]? {
        let stored: [ChatStoredMessage]
        switch scope {
        case .home:
            guard let conversationId else { return nil }
            stored = try await api.messages(sessionId: conversationId)
        case .meeting(let id):
            stored = try await api.meetingMessages(meetingId: id)
        }
        return stored.map { ChatMessage(id: $0.id ?? UUID().uuidString, role: $0.role == "user" ? .user : .assistant, text: $0.content) }
    }

    /// Timings only: event kinds, tool names and elapsed time. Anything that
    /// can carry what the user asked (step labels, text) stays private.
    private func logTiming(_ event: ChatStreamEvent) {
        let ms = (ContinuousClock.now - turnStarted).components
        let elapsed = Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000)
        switch event.type {
        case "step": chatLog.info("chat timing +\(elapsed, privacy: .public)ms step \(event.step?.status ?? "", privacy: .public): \(event.step?.label ?? "", privacy: .private)")
        case "tool_call": chatLog.info("chat timing +\(elapsed, privacy: .public)ms tool_call \(event.toolCall?.name ?? "", privacy: .public)")
        case "tool_result": chatLog.info("chat timing +\(elapsed, privacy: .public)ms tool_result \(event.toolResult?.name ?? "", privacy: .public)")
        case "chunk" where !sawFirstText:
            sawFirstText = true
            chatLog.info("chat timing +\(elapsed, privacy: .public)ms first text")
        case "done", "error", "conversation_id": chatLog.info("chat timing +\(elapsed, privacy: .public)ms \(event.type, privacy: .public)")
        default: break
        }
    }

    private func setLast(_ change: (inout ChatMessage) -> Void) {
        guard let i = messages.indices.last(where: { messages[$0].role == .assistant && !messages[$0].isReceipt }) else { return }
        change(&messages[i])
    }

    // MARK: - Approvals

    func confirm(cardId: String, in messageId: String, approve: Bool) async {
        guard let m = messages.firstIndex(where: { $0.id == messageId }),
              let c = messages[m].cards.firstIndex(where: { $0.id == cardId }),
              messages[m].cards[c].confirmation != .working,
              let pendingId = messages[m].cards[c].pendingId else { return }
        messages[m].cards[c].confirmation = .working
        let outcome: ChatToolCard.Confirmation
        var receipt: String?
        do {
            let response = try await api.confirm(pendingId: pendingId, confirmed: approve)
            let note = response.continuation?.message
            if !approve {
                outcome = .declined
            } else if response.success {
                outcome = .done(note ?? "Done")
                receipt = note
            } else {
                outcome = .failed(response.error ?? note ?? "That didn't work.")
            }
        } catch {
            outcome = .failed(UserFacingError.message(for: error))
        }
        guard let m = messages.firstIndex(where: { $0.id == messageId }),
              let c = messages[m].cards.firstIndex(where: { $0.id == cardId }) else { return }
        messages[m].cards[c].confirmation = outcome
        if let receipt {
            var message = ChatMessage(role: .assistant, text: receipt)
            message.isReceipt = true
            messages.append(message)
        }
    }

    func artifactURL(id: String) async -> URL? {
        do {
            return try await api.artifactURL(id: id)
        } catch {
            notice = UserFacingError.message(for: error)
            return nil
        }
    }

    // MARK: - Sessions

    public func newChat() {
        stop()
        cacheCurrentSession()
        historyLoad = UUID()
        isLoadingHistory = false
        messages = []
        followUps = []
        conversationId = nil
        lastTurnBody = nil
        turnWasCutOff = false
    }

    public func refreshSessions() async {
        guard scope == .home, let response = try? await api.sessions() else { return }
        sessions = response.sessions
    }

    /// Shows the copy from the last visit at once, if there is one, and
    /// replaces it only when the server's differs.
    public func open(_ session: ChatSessionSummary) async {
        stop()
        cacheCurrentSession()
        let load = UUID()
        historyLoad = load
        conversationId = session.id
        followUps = []
        lastTurnBody = nil
        turnWasCutOff = false
        let cached = sessionCache[session.id]
        messages = cached ?? []
        isLoadingHistory = cached == nil
        do {
            let stored = try await api.messages(sessionId: session.id)
            guard historyLoad == load, !isStreaming else { return }
            let fresh = stored.map { ChatMessage(id: $0.id ?? UUID().uuidString, role: $0.role == "user" ? .user : .assistant, text: $0.content) }
            if !Self.sameTranscript(messages, fresh) { messages = fresh }
            cacheCurrentSession()
        } catch {
            guard historyLoad == load, !isStreaming else { return }
            if cached == nil {
                notice = "Couldn't open that conversation. \(UserFacingError.message(for: error))"
            }
        }
        isLoadingHistory = false
    }

    nonisolated static func sameTranscript(_ a: [ChatMessage], _ b: [ChatMessage]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.role == $1.role && $0.text == $1.text && $0.error == $1.error }
    }

    private func cacheCurrentSession() {
        guard scope == .home, let id = conversationId, !messages.isEmpty, !isStreaming else { return }
        sessionCache[id] = messages
        sessionCacheOrder.removeAll { $0 == id }
        sessionCacheOrder.append(id)
        if sessionCacheOrder.count > Self.sessionCacheLimit {
            sessionCache[sessionCacheOrder.removeFirst()] = nil
        }
    }

    /// Open a session by id (a background job's receipt).
    public func openSession(id: String, title: String?) async {
        await open(ChatSessionSummary(id: id, title: title, preview: nil, updatedAt: nil))
    }

    /// Meeting chat: load what was asked before.
    public func loadMeetingHistory() async {
        guard case .meeting(let id) = scope, messages.isEmpty else { return }
        let load = UUID()
        historyLoad = load
        isLoadingHistory = true
        defer { if historyLoad == load { isLoadingHistory = false } }
        do {
            let stored = try await api.meetingMessages(meetingId: id)
            guard historyLoad == load, messages.isEmpty else { return }
            messages = stored.map { ChatMessage(id: $0.id ?? UUID().uuidString, role: $0.role == "user" ? .user : .assistant, text: $0.content) }
        } catch {
            guard historyLoad == load else { return }
            notice = "Couldn't load earlier questions. \(UserFacingError.message(for: error))"
        }
    }

    public func rename(_ session: ChatSessionSummary, to title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await api.rename(sessionId: session.id, title: String(trimmed.prefix(200)))
        } catch {
            notice = "Couldn't rename the conversation. \(UserFacingError.message(for: error))"
        }
        await refreshSessions()
    }

    public func delete(_ session: ChatSessionSummary) async {
        let before = sessions
        sessions.removeAll { $0.id == session.id }
        do {
            try await api.delete(sessionId: session.id)
            if conversationId == session.id { newChat() }
            sessionCache[session.id] = nil
            sessionCacheOrder.removeAll { $0 == session.id }
        } catch {
            sessions = before
            notice = "Couldn't delete the conversation. \(UserFacingError.message(for: error))"
            return
        }
        await refreshSessions()
    }

    public func clearMeetingChat() async {
        guard case .meeting(let id) = scope else { return }
        do {
            try await api.deleteMeetingChat(meetingId: id)
            newChat()
        } catch {
            notice = "Couldn't clear this chat. \(UserFacingError.message(for: error))"
        }
    }

    // MARK: - Request bodies

    struct HistoryItem: Encodable, Sendable {
        let role: String
        let content: String
    }

    struct Part: Encodable, Sendable {
        let type: String
        let text: String?
        let mediaType: String?
        let url: String?
        let filename: String?
    }

    struct Selection: Encodable, Sendable {
        let pendingId: String
        let optionId: String
    }

    struct ProviderContext: Encodable, Sendable {
        let mentionedIntegrations: [String]
    }

    struct HomeRequest: Encodable, Sendable {
        let message: String?
        let parts: [Part]?
        let conversationId: String?
        let history: [HistoryItem]?
        let selection: Selection?
        let providerContext: ProviderContext?
        let timezone: String
    }

    struct MeetingRequest: Encodable, Sendable {
        let question: String
        let context: String?
        let parts: [Part]?
    }

    enum TurnBody {
        case home(HomeRequest)
        case meeting(MeetingRequest)

        /// The same request, in the conversation the server has since
        /// assigned (a retry after `conversation_id` arrived).
        func continuing(_ conversationId: String?) -> TurnBody {
            guard case .home(let request) = self, let conversationId else { return self }
            return .home(HomeRequest(
                message: request.message,
                parts: request.parts,
                conversationId: conversationId,
                history: request.history,
                selection: request.selection,
                providerContext: request.providerContext,
                timezone: request.timezone
            ))
        }
    }

    private func makeBody(text: String?, attachments: [ChatAttachment], mentions: [String], history: [HistoryItem], selection: Selection?) -> TurnBody {
        let files = attachments.map { Part(type: "file", text: nil, mediaType: $0.mediaType, url: $0.dataURL, filename: $0.filename) }
        switch scope {
        case .home:
            return .home(HomeRequest(
                message: text.map { String($0.prefix(4_000)) },
                parts: files.isEmpty ? nil : ([Part(type: "text", text: text ?? "", mediaType: nil, url: nil, filename: nil)] + files),
                conversationId: conversationId,
                history: history.isEmpty ? nil : history,
                selection: selection,
                providerContext: mentions.isEmpty ? nil : ProviderContext(mentionedIntegrations: mentions),
                timezone: TimeZone.current.identifier
            ))
        case .meeting:
            return .meeting(MeetingRequest(
                question: String((text ?? "").prefix(1_000)),
                context: meetingContext.map { String($0.prefix(5_000)) },
                parts: files.isEmpty ? nil : files
            ))
        }
    }

    /// The last 20 text turns, as desktop sends (`lib/chat-history.ts`).
    private func historyForRequest() -> [HistoryItem] {
        messages
            .filter { !$0.isReceipt && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(20)
            .map { HistoryItem(role: $0.role.rawValue, content: String($0.text.prefix(4_000))) }
    }
}

#if DEBUG
extension ChatConversation {
    /// CB_DEV_CHAT_SAMPLE=1: a finished answer with long Markdown, a table, a
    /// code block and tool cards, and a few past conversations (simulator checks).
    func loadSample() {
        let results = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(#"""
        {
          "search": {"type": "web_search_results", "results": [
            {"title": "Northwind launch checklist for the Q3 release and every team involved", "url": "https://www.northwind.co/launch"},
            {"title": "Onboarding v2 rollout plan", "url": "https://docs.northwind.co/onboarding"},
            {"title": "Android scope review notes", "url": "https://linear.app/northwind/android"}
          ]},
          "event": {"type": "calendar_event_preview", "requiresConfirmation": true, "pendingId": "p1", "event": {
            "title": "Launch QA day", "attendees": ["priya@northwind.co", "sam@northwind.co", "daniel@northwind.co"],
            "startTime": "2026-11-19T10:00:00Z", "endTime": "2026-11-19T12:00:00Z", "location": "Zoom",
            "description": "Final QA pass before Thursday's launch. Bring the onboarding v2 checklist and the Android build notes."
          }},
          "file": {"type": "generated_file", "title": "Q3 launch brief", "kind": "pdf", "artifactId": "art_demo"}
        }
        """#.utf8))) ?? [:]
        var answer = ChatMessage(role: .assistant, text: """
        ## Q3 launch sync

        In yesterday's **Q3 launch sync** the team agreed to move the launch to **Thursday, Nov 20** so design can sign off on onboarding first, and to ship onboarding v2 behind a flag for 10% of new teams before going to everyone a week later.

        | Owner | Task | Due |
        | --- | --- | --- |
        | Priya Nair | Final onboarding designs | Tue, Nov 18 |
        | Sam Lee | Launch email draft | Wed, Nov 19 |
        | Daniel Ortiz | Cut offline mode from Android v1 | Wed, Nov 19 |

        - **Pricing:** keep the Pro price; add an annual plan with two months free.
        - **Risk:** the Android build is a week behind, so offline mode leaves v1 instead of the date slipping.

        > Fine, Thursday the twentieth it is. Let's ship onboarding v2 behind a flag first.

        ```json
        { "flag": "onboarding_v2", "rollout": { "newTeams": 0.1, "fullRolloutAfterDays": 7 }, "owner": "priya@northwind.co" }
        ```

        1. Post the new date in #launch.
        2. Book the QA day on Wednesday.
        3. Send the brief to Acme Health before their renewal call.
        """)
        answer.steps = [
            .init(id: "s1", label: "Searched your meetings", status: "complete", toolCallId: nil),
            .init(id: "s2", label: "Read the Q3 launch sync", status: "complete", toolCallId: nil),
        ]
        answer.cards = [
            ChatToolCard(id: "c1", name: "web_search", result: results["search"]),
            ChatToolCard(id: "c2", name: "create_calendar_event", result: results["event"], confirmation: .pending),
            ChatToolCard(id: "c3", name: "generate_document", result: results["file"]),
        ]
        sessions = [
            ChatSessionSummary(id: "conv_demo", title: "Q3 launch sync recap", preview: "What did we decide in the Q3 launch sync?", updatedAt: .now),
            ChatSessionSummary(id: "conv_acme", title: "Acme Health renewal prep", preview: "Prep me for the Acme Health renewal call", updatedAt: .now),
            ChatSessionSummary(id: "conv_hiring", title: "Senior iOS hiring debrief", preview: "Summarize the hiring debrief", updatedAt: .now),
        ]
        conversationId = "conv_demo"
        messages = [ChatMessage(role: .user, text: "What did we decide in the Q3 launch sync? Put the owners in a table."), answer]
        followUps = ["Draft the launch email", "Who owns the Android scope cut?"]
    }
}
#endif
