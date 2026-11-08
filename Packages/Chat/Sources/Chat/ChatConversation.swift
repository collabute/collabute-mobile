import Foundation
import Networking
import Observation
import os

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
    /// For meeting chat: the brief, sent as context like desktop does.
    public var meetingContext: String?

    private let client: ChatClient
    private let api: ChatAPI
    private var streamTask: Task<Void, Never>?
    private var turnStarted = ContinuousClock.now
    private var sawFirstText = false

    public init(scope: ChatScope, client: ChatClient, api: ChatAPI) {
        self.scope = scope
        self.client = client
        self.api = api
    }

    public var currentTitle: String? {
        guard let conversationId else { return nil }
        return sessions.first { $0.id == conversationId }?.title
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

    public func stop() {
        streamTask?.cancel()
        streamTask = nil
        finishStreaming()
    }

    private func startTurn(body: TurnBody) {
        followUps = []
        let assistant = ChatMessage(role: .assistant, text: "")
        messages.append(assistant)
        setLast { $0.isStreaming = true }
        isStreaming = true

        let path: String
        switch scope {
        case .home: path = "/api/chat/stream"
        case .meeting(let id): path = "/api/meetings/\(id)/qa/stream"
        }
        let stream: AsyncThrowingStream<ChatStreamEvent, Error>
        switch body {
        case .home(let request): stream = client.stream(path: path, body: request)
        case .meeting(let request): stream = client.stream(path: path, body: request)
        }

        turnStarted = .now
        sawFirstText = false
        streamTask = Task { [weak self] in
            do {
                for try await event in stream {
                    guard let self else { return }
                    self.apply(event)
                }
            } catch {
                self?.setLast { $0.error = UserFacingError.message(for: error) }
            }
            self?.finishStreaming()
            if self?.scope == .home { await self?.refreshSessions() }
        }
    }

    private func finishStreaming() {
        isStreaming = false
        setLast { message in
            message.isStreaming = false
            if message.text.isEmpty, message.cards.isEmpty, message.error == nil, message.role == .assistant {
                message.error = "No answer came back. Try again."
            }
        }
    }

    // MARK: - Events

    private func apply(_ event: ChatStreamEvent) {
        let ms = (ContinuousClock.now - turnStarted).components
        let elapsed = Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000)
        switch event.type {
        case "step": chatLog.info("chat timing +\(elapsed, privacy: .public)ms step \(event.step?.status ?? "", privacy: .public): \(event.step?.label ?? "", privacy: .public)")
        case "tool_call": chatLog.info("chat timing +\(elapsed, privacy: .public)ms tool_call \(event.toolCall?.name ?? "", privacy: .public)")
        case "tool_result": chatLog.info("chat timing +\(elapsed, privacy: .public)ms tool_result \(event.toolResult?.name ?? "", privacy: .public)")
        case "chunk" where !sawFirstText:
            sawFirstText = true
            chatLog.info("chat timing +\(elapsed, privacy: .public)ms first text")
        case "done", "error", "conversation_id": chatLog.info("chat timing +\(elapsed, privacy: .public)ms \(event.type, privacy: .public)")
        default: break
        }
        switch event.type {
        case "conversation_id":
            if let id = event.conversationId ?? event.content { conversationId = id }
        case "chunk":
            if let text = event.content { setLast { $0.text += text } }
        case "reasoning":
            if let text = event.content { setLast { $0.reasoning += text } }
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
            setLast { $0.error = event.error ?? event.content ?? "Something went wrong." }
        default:
            break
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
              let pendingId = messages[m].cards[c].pendingId else { return }
        messages[m].cards[c].confirmation = .working
        do {
            let response = try await api.confirm(pendingId: pendingId, confirmed: approve)
            let note = response.continuation?.message
            if !approve {
                messages[m].cards[c].confirmation = .declined
            } else if response.success {
                messages[m].cards[c].confirmation = .done(note ?? "Done")
            } else {
                messages[m].cards[c].confirmation = .failed(response.error ?? note ?? "That didn't work.")
            }
            if let note, approve {
                var receipt = ChatMessage(role: .assistant, text: note)
                receipt.isReceipt = true
                messages.append(receipt)
            }
        } catch {
            messages[m].cards[c].confirmation = .failed(UserFacingError.message(for: error))
        }
    }

    func artifactURL(id: String) async -> URL? {
        try? await api.artifactURL(id: id)
    }

    // MARK: - Sessions

    public func newChat() {
        stop()
        messages = []
        followUps = []
        conversationId = nil
    }

    public func refreshSessions() async {
        guard scope == .home, let response = try? await api.sessions() else { return }
        sessions = response.sessions
    }

    public func open(_ session: ChatSessionSummary) async {
        stop()
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        conversationId = session.id
        followUps = []
        let stored = (try? await api.messages(sessionId: session.id)) ?? []
        messages = stored.map { ChatMessage(id: $0.id ?? UUID().uuidString, role: $0.role == "user" ? .user : .assistant, text: $0.content) }
    }

    /// Open a session by id (a background job's receipt).
    public func openSession(id: String, title: String?) async {
        await open(ChatSessionSummary(id: id, title: title, preview: nil, updatedAt: nil))
    }

    /// Meeting chat: load what was asked before.
    public func loadMeetingHistory() async {
        guard case .meeting(let id) = scope, messages.isEmpty else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        let stored = (try? await api.meetingMessages(meetingId: id)) ?? []
        messages = stored.map { ChatMessage(id: $0.id ?? UUID().uuidString, role: $0.role == "user" ? .user : .assistant, text: $0.content) }
    }

    public func rename(_ session: ChatSessionSummary, to title: String) async {
        try? await api.rename(sessionId: session.id, title: title)
        await refreshSessions()
    }

    public func delete(_ session: ChatSessionSummary) async {
        try? await api.delete(sessionId: session.id)
        if conversationId == session.id { newChat() }
        await refreshSessions()
    }

    public func clearMeetingChat() async {
        guard case .meeting(let id) = scope else { return }
        try? await api.deleteMeetingChat(meetingId: id)
        newChat()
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
