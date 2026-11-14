import Foundation

// The chat model, following desktop and meeting-service `chat.types.ts`.

/// One SSE event from `/api/chat/stream` or `/api/meetings/:id/qa/stream`.
public struct ChatStreamEvent: Decodable, Sendable {
    public struct Step: Decodable, Sendable, Hashable {
        public let id: String
        public let label: String
        /// started, complete or error.
        public let status: String
        public let toolCallId: String?
    }

    public struct ToolCall: Decodable, Sendable {
        public let id: String
        public let name: String
    }

    public struct ToolResult: Decodable, Sendable {
        public let id: String
        public let name: String?
        public let result: JSONValue?
    }

    public struct Artifact: Decodable, Sendable {
        public let toolCallId: String?
        public let artifactId: String?
        public let kind: String?
        public let title: String?
        public let status: String?
    }

    public let type: String
    public let content: String?
    public let error: String?
    public let step: Step?
    public let toolCall: ToolCall?
    public let toolResult: ToolResult?
    public let suggestions: [String]?
    public let conversationId: String?
    public let artifact: Artifact?

    /// `done` and `error` end a turn; the server sends nothing after them.
    public var isTerminal: Bool { type == "done" || type == "error" }
}

/// A tool call and, once it arrives, its result. Rendered as a card.
public struct ChatToolCard: Identifiable, Hashable, Sendable {
    public enum Confirmation: Hashable, Sendable {
        case none
        case pending
        case working
        case done(String)
        case declined
        case failed(String)
    }

    public let id: String
    public var name: String
    public var result: JSONValue?
    public var confirmation: Confirmation = .none
    /// Live title/status of a generated file (`artifact` events).
    public var artifactId: String?
    public var artifactTitle: String?
    public var artifactStatus: String?

    public var type: String { result?["type"]?.string ?? name }
    public var isLoading: Bool { result == nil }
    public var pendingId: String? { result?["pendingId"]?.string }
    public var needsConfirmation: Bool { result?["requiresConfirmation"]?.bool == true && pendingId != nil }
    public var error: String? { result?["error"]?.string }
}

public enum ChatRole: String, Codable, Sendable {
    case user
    case assistant
}

public struct ChatAttachment: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let filename: String
    public let mediaType: String
    public let data: Data

    public init(filename: String, mediaType: String, data: Data) {
        self.filename = filename
        self.mediaType = mediaType
        self.data = data
    }

    var dataURL: String { "data:\(mediaType);base64,\(data.base64EncodedString())" }
}

public struct ChatMessage: Identifiable, Hashable, Sendable {
    public let id: String
    public let role: ChatRole
    public var text: String
    public var reasoning: String = ""
    public var steps: [ChatStreamEvent.Step] = []
    public var cards: [ChatToolCard] = []
    public var attachmentNames: [String] = []
    public var isStreaming = false
    public var error: String?
    /// A system note after an approval ("Event created").
    public var isReceipt = false

    public init(id: String = UUID().uuidString, role: ChatRole, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

// MARK: - Sessions

public struct ChatSessionSummary: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String?
    public let preview: String?
    public let updatedAt: Date?

    public init(id: String, title: String?, preview: String?, updatedAt: Date?) {
        self.id = id
        self.title = title
        self.preview = preview
        self.updatedAt = updatedAt
    }
}

public struct ChatMeetingChatSummary: Decodable, Sendable, Hashable {
    public let meetingId: String
    public let title: String?
    public let updatedAt: Date?
}

struct ChatSessionsResponse: Decodable, Sendable {
    let sessions: [ChatSessionSummary]
    let meetingChats: [ChatMeetingChatSummary]?
}

struct ChatStoredMessage: Decodable, Sendable {
    let id: String?
    let role: String
    let content: String
}

struct ChatStoredMessagesResponse: Decodable, Sendable {
    let messages: [ChatStoredMessage]
}

/// Where a conversation lives: Home chat, or a meeting's Q&A.
public enum ChatScope: Hashable, Sendable {
    case home
    case meeting(id: String)
}
