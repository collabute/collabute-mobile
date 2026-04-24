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
    public let suggestions: [Suggestion]
    public let emptyStateHeadline: String?

    public private(set) var messages: [ChatMessage] = []
    public private(set) var status: Status = .idle
    public private(set) var conversationId: String?

    private let client: ChatClient
    private let providerType: String?
    private let aiOptionsProvider: @MainActor () -> ChatAIOptions
    private var currentStreamTask: Task<Void, Never>?

    public init(
        client: ChatClient,
        endpoint: ChatClient.Endpoint,
        providerType: String? = nil,
        seed: [ChatMessage] = [],
        suggestions: [Suggestion] = [],
        emptyStateHeadline: String? = nil,
        aiOptionsProvider: @escaping @MainActor () -> ChatAIOptions = { ChatAIOptions() }
    ) {
        self.client = client
        self.endpoint = endpoint
        self.providerType = providerType
        self.messages = seed
        self.suggestions = suggestions
        self.emptyStateHeadline = emptyStateHeadline
        self.aiOptionsProvider = aiOptionsProvider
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
        if case .streaming = status {
            if let last = messages.last, last.role == .assistant, last.isStreaming {
                if last.text.isEmpty {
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
        if let last = messages.last, last.role == .assistant, last.text.isEmpty {
            messages.removeLast()
        }
        send(lastUser)
    }

    public func clear() {
        messages.removeAll()
        status = .idle
        conversationId = nil
    }

    // MARK: - Private

    private func startStream(assistantMessageId: UUID, userText: String) {
        let ai = aiOptionsProvider()
        let request = ChatRequest(
            message: userText,
            conversationId: conversationId,
            providerType: providerType,
            parts: [.text(userText)],
            retrieval: RetrievalConfig(enabled: ai.memoryEnabled),
            model: ai.model,
            tone: ai.tone,
            shareWithTeam: ai.shareWithTeam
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
            guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
            messages[idx].text += text
        case .done:
            guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
            messages[idx].isStreaming = false
            status = .idle
        case .error(let message):
            status = .failed(message)
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].isStreaming = false
                if messages[idx].text.isEmpty {
                    messages.remove(at: idx)
                }
            }
        // Silent for now — ready to surface in a future polish pass.
        case .toolCall, .toolResult, .step, .retrievalSummary:
            break
        }
    }

    private func finalize(messageId: UUID, error: Error?) async {
        if let error {
            let message = (error as? APIError)?.userMessage ?? String(describing: error)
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

