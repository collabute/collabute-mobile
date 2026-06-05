import Foundation

// MARK: - Request

public struct ChatRequest: Codable, Sendable {
    public var message: String?
    public var conversationId: String?
    public var meetingId: String?
    public var taskId: String?        // for /api/tasks/:id/ai/stream
    public var providerType: String?  // "LINEAR" | "JIRA" | …
    public var parts: [ChatMessagePart]?
    public var retrieval: RetrievalConfig?

    public init(
        message: String? = nil,
        conversationId: String? = nil,
        meetingId: String? = nil,
        taskId: String? = nil,
        providerType: String? = nil,
        parts: [ChatMessagePart]? = nil,
        retrieval: RetrievalConfig? = nil
    ) {
        self.message = message
        self.conversationId = conversationId
        self.meetingId = meetingId
        self.taskId = taskId
        self.providerType = providerType
        self.parts = parts
        self.retrieval = retrieval
    }

    /// Omit null fields so backends that don't expect them don't choke.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(message, forKey: .message)
        try c.encodeIfPresent(conversationId, forKey: .conversationId)
        try c.encodeIfPresent(meetingId, forKey: .meetingId)
        try c.encodeIfPresent(taskId, forKey: .taskId)
        try c.encodeIfPresent(providerType, forKey: .providerType)
        try c.encodeIfPresent(parts, forKey: .parts)
        try c.encodeIfPresent(retrieval, forKey: .retrieval)
    }
}

public enum ChatMessagePart: Codable, Sendable, Hashable {
    case text(String)
    case file(mediaType: String, url: String, filename: String?)

    enum CodingKeys: String, CodingKey { case type, text, mediaType, url, filename }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "text":
            self = .text(try c.decode(String.self, forKey: .text))
        case "file":
            self = .file(
                mediaType: try c.decode(String.self, forKey: .mediaType),
                url: try c.decode(String.self, forKey: .url),
                filename: try c.decodeIfPresent(String.self, forKey: .filename)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c, debugDescription: "Unknown part type \(type)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let t):
            try c.encode("text", forKey: .type)
            try c.encode(t, forKey: .text)
        case .file(let mediaType, let url, let filename):
            try c.encode("file", forKey: .type)
            try c.encode(mediaType, forKey: .mediaType)
            try c.encode(url, forKey: .url)
            try c.encodeIfPresent(filename, forKey: .filename)
        }
    }
}

public struct RetrievalConfig: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var maxItems: Int?
    public init(enabled: Bool = true, maxItems: Int? = nil) {
        self.enabled = enabled
        self.maxItems = maxItems
    }
    public static let `default` = RetrievalConfig(enabled: true, maxItems: nil)
}

// MARK: - Streaming events

public enum ChatStreamEvent: Sendable, Equatable {
    case chunk(String)
    case toolCall(id: String, name: String)
    case toolResult(id: String)
    case step(label: String, status: String)
    case retrievalSummary(String)
    /// Backend emits this once at the start of a stream so the client can
    /// pin the conversation id before any other event arrives. Required so
    /// follow-up turns can be sent with the same id (server-side history /
    /// summarization keys off this).
    case conversationId(String)
    case done
    case error(String)
}

/// Decoder for the wire format emitted by `POST /api/chat/stream` and
/// `POST /api/tasks/:id/ai/stream`. Line prefix stripping is done by
/// `ChatClient`; this decodes the JSON body.
struct ChatStreamWireEvent: Decodable {
    let type: String
    let content: String?
    let error: String?
    let conversationId: String?
    let toolCall: ToolCall?
    let toolResult: ToolResult?
    let step: Step?
    let retrievalSummary: RetrievalSummary?

    struct ToolCall: Decodable { let id: String; let name: String }
    struct ToolResult: Decodable { let id: String }
    struct Step: Decodable { let id: String; let label: String; let status: String }
    struct RetrievalSummary: Decodable { let summary: String? }

    func toEvent() -> ChatStreamEvent? {
        switch type {
        case "chunk":
            return .chunk(content ?? "")
        case "tool_call":
            guard let t = toolCall else { return nil }
            return .toolCall(id: t.id, name: t.name)
        case "tool_result":
            guard let t = toolResult else { return nil }
            return .toolResult(id: t.id)
        case "step":
            guard let s = step else { return nil }
            return .step(label: s.label, status: s.status)
        case "retrieval_summary":
            return .retrievalSummary(retrievalSummary?.summary ?? "")
        case "conversation_id":
            guard let id = conversationId, !id.isEmpty else { return nil }
            return .conversationId(id)
        case "done":
            return .done
        case "error":
            return .error(error ?? "Stream error")
        default:
            return nil
        }
    }
}

// MARK: - UI message

public struct ChatMessage: Identifiable, Sendable, Hashable {
    public enum Role: Sendable, Hashable { case user, assistant }

    public let id: UUID
    public var role: Role
    public var text: String
    public var source: String?
    public var createdAt: Date
    public var isStreaming: Bool

    public init(
        id: UUID = UUID(), role: Role, text: String,
        source: String? = nil, createdAt: Date = .now, isStreaming: Bool = false
    ) {
        self.id = id; self.role = role; self.text = text
        self.source = source; self.createdAt = createdAt; self.isStreaming = isStreaming
    }
}
