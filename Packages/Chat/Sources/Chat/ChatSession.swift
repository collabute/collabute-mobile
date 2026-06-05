import Foundation
import SwiftUI
import Observation
import Networking

/// Manages a single conversation — message history, in-flight streaming
/// assistant reply, suggestions, and cancellation.
@Observable
@MainActor
public final class ChatSession {

    public struct Suggestion: Sendable, Hashable, Identifiable {
        public let id: UUID
        public let icon: String // SF Symbol
        public let label: String
        public init(icon: String, label: String) {
            self.id = UUID()
            self.icon = icon
            self.label = label
        }
    }

    public enum Status: Equatable, Sendable { case idle, streaming, failed(String) }

    public let endpoint: ChatClient.Endpoint
    public private(set) var suggestions: [Suggestion]
    public let emptyStateHeadline: String?

    public private(set) var messages: [ChatMessage] = []
    public private(set) var status: Status = .idle
    public private(set) var conversationId: String?

    private let client: ChatClient
    private let providerType: String?
    /// Context sent as a leading text part on the FIRST request only, before
    /// the user's question. The backend joins parts with newlines and feeds
    /// the result to the LLM, so this acts as scoped grounding for the
    /// conversation. Backend conversation history (Redis, 24h) carries it
    /// forward on subsequent turns — no need to resend.
    private let firstTurnContext: String?
    private var currentStreamTask: Task<Void, Never>?

    /// Chunk-coalescing buffer. The backend can deliver 200+ token chunks
    /// inside a single TCP burst. Mutating `messages[idx].text` per chunk
    /// triggers a SwiftUI re-render per chunk and `onChange(scrollTo)`
    /// thrashes ("update multiple times per frame" warning), so the UI
    /// finishes painting long after bytes have arrived. We accumulate
    /// chunks here and flush them once per display frame instead.
    private var pendingChunkText: String = ""
    private var pendingChunkAssistantId: UUID?
    private var chunkFlushTask: Task<Void, Never>?
    private var progressPlaceholderAssistantIds: Set<UUID> = []

    public init(
        client: ChatClient,
        endpoint: ChatClient.Endpoint,
        providerType: String? = nil,
        firstTurnContext: String? = nil,
        seed: [ChatMessage] = [],
        suggestions: [Suggestion] = [],
        emptyStateHeadline: String? = nil
    ) {
        self.client = client
        self.endpoint = endpoint
        self.providerType = providerType
        self.firstTurnContext = firstTurnContext
        self.messages = seed
        self.suggestions = suggestions
        self.emptyStateHeadline = emptyStateHeadline
    }

    // MARK: - Public API

    /// Send a user message and stream the assistant reply back onto the history.
    public func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, status != .streaming else { return }

        let userMessage = ChatMessage(role: .user, text: trimmed)
        messages.append(userMessage)

        // Create an empty assistant bubble immediately — it fills in as tokens arrive.
        let assistantMessage = ChatMessage(role: .assistant, text: "", isStreaming: true)
        messages.append(assistantMessage)

        status = .streaming
        startStream(assistantMessageId: assistantMessage.id, userText: trimmed)
    }

    public func cancel() {
        currentStreamTask?.cancel()
        currentStreamTask = nil
        flushPendingChunks()
        if case .streaming = status {
            if let last = messages.last, last.role == .assistant, last.isStreaming {
                if last.text.isEmpty || progressPlaceholderAssistantIds.contains(last.id) {
                    progressPlaceholderAssistantIds.remove(last.id)
                    messages.removeLast()
                } else {
                    messages[messages.count - 1].isStreaming = false
                }
            }
            status = .idle
        }
    }

    public func retry() {
        guard case .failed = status else { return }
        guard let lastUser = messages.last(where: { $0.role == .user })?.text else { return }
        // Strip any trailing failed assistant placeholder.
        if let last = messages.last,
           last.role == .assistant,
           last.text.isEmpty || progressPlaceholderAssistantIds.contains(last.id) {
            progressPlaceholderAssistantIds.remove(last.id)
            messages.removeLast()
        }
        send(lastUser)
    }

    public func clear() {
        currentStreamTask?.cancel()
        currentStreamTask = nil
        chunkFlushTask?.cancel()
        chunkFlushTask = nil
        pendingChunkText.removeAll(keepingCapacity: true)
        pendingChunkAssistantId = nil
        progressPlaceholderAssistantIds.removeAll(keepingCapacity: true)
        messages.removeAll()
        status = .idle
        conversationId = nil
    }

    public func updateSuggestions(_ suggestions: [Suggestion]) {
        self.suggestions = suggestions
    }

    // MARK: - Private

    private func startStream(assistantMessageId: UUID, userText: String) {
        // First turn: prepend grounding context so the LLM is scoped to the
        // current meeting/task before it ever sees the user question. Skip on
        // subsequent turns — backend conversation history already carries it.
        let parts: [ChatMessagePart] = {
            if conversationId == nil, let ctx = firstTurnContext, !ctx.isEmpty {
                return [.text(ctx), .text(userText)]
            }
            return [.text(userText)]
        }()

        let request = ChatRequest(
            message: userText,
            conversationId: conversationId,
            providerType: providerType,
            parts: parts
        )

        currentStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.client.stream(request: request, to: self.endpoint)
            do {
                for try await event in stream {
                    if Task.isCancelled { break }
                    await self.apply(event: event, to: assistantMessageId)
                }
                await self.finalize(messageId: assistantMessageId, error: nil)
            } catch is CancellationError {
                // cancel() already cleaned up; nothing to do.
            } catch {
                await self.finalize(messageId: assistantMessageId, error: error)
            }
        }
    }

    private func apply(event: ChatStreamEvent, to id: UUID) async {
        switch event {
        case .chunk(let text):
            clearProgressPlaceholder(for: id)
            // Buffer instead of mutating per-chunk. See `pendingChunkText`
            // doc comment above for the why.
            if pendingChunkAssistantId != id {
                flushPendingChunks()
                pendingChunkAssistantId = id
            }
            pendingChunkText.append(text)
            scheduleChunkFlush()
        case .conversationId(let cid):
            // Backend pins this id at stream start. Capture it so subsequent
            // turns echo it back and the server-side history thread is reused.
            if conversationId == nil { conversationId = cid }
        case .done:
            flushPendingChunks()
            clearProgressPlaceholder(for: id)
            guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
            messages[idx].isStreaming = false
            status = .idle
        case .error(let message):
            flushPendingChunks()
            clearProgressPlaceholder(for: id)
            status = .failed(message)
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].isStreaming = false
                if messages[idx].text.isEmpty {
                    messages.remove(at: idx)
                }
            }
            progressPlaceholderAssistantIds.remove(id)
        case .step(let label, let status):
            if status == "started" {
                setProgressPlaceholder(label, for: id)
            }
        case .toolCall(_, let name):
            setProgressPlaceholder(progressLabel(forTool: name), for: id)
        case .toolResult:
            break
        case .retrievalSummary(let summary):
            if !summary.isEmpty {
                setProgressPlaceholder(summary, for: id)
            }
        }
    }

    private func setProgressPlaceholder(_ text: String, for id: UUID) {
        guard pendingChunkText.isEmpty else { return }
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        guard messages[idx].text.isEmpty || progressPlaceholderAssistantIds.contains(id) else { return }
        messages[idx].text = text
        progressPlaceholderAssistantIds.insert(id)
    }

    private func clearProgressPlaceholder(for id: UUID) {
        guard progressPlaceholderAssistantIds.contains(id) else { return }
        guard let idx = messages.firstIndex(where: { $0.id == id }) else {
            progressPlaceholderAssistantIds.remove(id)
            return
        }
        messages[idx].text = ""
        progressPlaceholderAssistantIds.remove(id)
    }

    private func progressLabel(forTool name: String) -> String {
        switch name {
        case "fetchWorkspaceContext": return "Loading workspace context"
        case "getUpcomingCalendarEvents", "getCalendarEventsForDate": return "Checking your calendar"
        case "getRecentMeetings", "searchMeetings": return "Searching meetings"
        case "getMeetingSummary": return "Loading meeting summary"
        case "getMeetingTranscript": return "Reading transcript"
        case "getMyTasks", "getOverdueTasks", "getRecentTaskActivity": return "Checking tasks"
        case "listVercelProjects", "listVercelDeployments", "getVercelDeployment": return "Checking Vercel"
        case "getSlackMessages", "searchSlackMessages": return "Searching Slack"
        default:
            let spaced = name.replacingOccurrences(
                of: "([a-z0-9])([A-Z])",
                with: "$1 $2",
                options: .regularExpression
            )
            return "Using \(spaced)"
        }
    }

    // MARK: - Chunk batching

    /// One frame at 60 Hz. Coalescing chunks at this cadence yields a smooth
    /// "tokens streaming in" feel without overwhelming SwiftUI's diff/scroll.
    private static let chunkFlushIntervalNs: UInt64 = 16_000_000

    private func scheduleChunkFlush() {
        if chunkFlushTask != nil { return }
        chunkFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: ChatSession.chunkFlushIntervalNs)
            guard let self else { return }
            self.chunkFlushTask = nil
            self.flushPendingChunks()
        }
    }

    private func flushPendingChunks() {
        chunkFlushTask?.cancel()
        chunkFlushTask = nil
        guard !pendingChunkText.isEmpty else { return }
        guard let id = pendingChunkAssistantId,
              let idx = messages.firstIndex(where: { $0.id == id }) else {
            pendingChunkText.removeAll(keepingCapacity: true)
            pendingChunkAssistantId = nil
            return
        }
        messages[idx].text += pendingChunkText
        pendingChunkText.removeAll(keepingCapacity: true)
    }

    private func finalize(messageId: UUID, error: Error?) async {
        if let error {
            let message = UserFacingError.message(for: error)
            status = .failed(message)
            if let idx = messages.firstIndex(where: { $0.id == messageId }), messages[idx].text.isEmpty {
                messages.remove(at: idx)
            }
        } else {
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].isStreaming = false
            }
            if case .streaming = status { status = .idle }
        }
    }
}
