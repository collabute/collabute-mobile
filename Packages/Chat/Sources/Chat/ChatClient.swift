import Foundation
import Networking

/// The stream ended before the server said it was done: the connection
/// dropped mid-answer.
public enum ChatStreamError: Error, Sendable, Equatable {
    case interrupted
    /// The socket went away mid-answer (often the app being suspended).
    case connectionLost

    public var userMessage: String {
        switch self {
        case .interrupted: return "The answer was cut off. Try again."
        case .connectionLost: return "Connection lost. Try again."
        }
    }
}

/// Server-sent events from the chat endpoints: one `data: {json}` event per
/// SSE event, with `:` comment lines as keepalives (meeting-service sends one
/// every 15 s on long turns). Every turn ends with a `done` or `error` event;
/// a stream that closes without one was cut off.
public struct ChatClient: Sendable {
    public typealias TokenProvider = @Sendable () async -> String?

    private let baseURL: URL
    private let tokenProvider: TokenProvider
    private let unauthorizedHandler: UnauthorizedHandler?
    private let session: URLSession

    public init(
        baseURL: URL = CBEnvironment.apiURL,
        session: URLSession? = nil,
        tokenProvider: @escaping TokenProvider,
        unauthorizedHandler: UnauthorizedHandler? = nil
    ) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.unauthorizedHandler = unauthorizedHandler
        self.session = session ?? {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 120
            config.timeoutIntervalForResource = 600
            return URLSession(configuration: config)
        }()
    }

    func stream<Body: Encodable & Sendable>(path: String, body: Body) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let httpBody = try JSONEncoder().encode(body)
                    let (bytes, http) = try await openAuthorizedStream(
                        session: session,
                        tokenProvider: tokenProvider,
                        unauthorizedHandler: unauthorizedHandler
                    ) { token in
                        var request = URLRequest(url: baseURL.appending(path: path))
                        request.httpMethod = "POST"
                        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                        request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Collabute-Timezone")
                        request.httpBody = httpBody
                        return request
                    }
                    if !(200..<300).contains(http.statusCode) {
                        throw Self.error(forStatus: http.statusCode)
                    }

                    var decoder = ChatEventDecoder()
                    var parser = SSEParser()
                    for try await byte in bytes {
                        guard let payload = parser.feed(byte), let event = decoder.decode(payload) else { continue }
                        continuation.yield(event)
                        if event.isTerminal { break }
                    }
                    if !decoder.sawTerminal, let payload = parser.finish(), let event = decoder.decode(payload) {
                        continuation.yield(event)
                    }
                    try Task.checkCancellation()
                    guard decoder.sawTerminal else { throw ChatStreamError.interrupted }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as URLError {
                    continuation.finish(throwing: Self.error(for: error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func error(forStatus status: Int) -> APIError {
        switch status {
        case 401: return .unauthorized
        case 403: return .forbidden
        case 404: return .notFound
        case 429: return .rateLimited(retryAfter: nil)
        default: return .server(status: status, message: "Chat request failed")
        }
    }

    /// A dropped socket isn't being offline: it is what a suspended app sees
    /// on return, with the network fine.
    static func error(for error: URLError) -> Error {
        if error.code == .networkConnectionLost { return ChatStreamError.connectionLost }
        return APIError.from(transportError: error)
    }
}

/// Turns SSE payloads into events. A payload that isn't a chat event is
/// skipped (and counted in debug builds) instead of stalling the stream.
struct ChatEventDecoder {
    private let decoder = JSONDecoder()
    private(set) var sawTerminal = false
    private(set) var skipped = 0

    mutating func decode(_ payload: String) -> ChatStreamEvent? {
        guard let event = try? decoder.decode(ChatStreamEvent.self, from: Data(payload.utf8)) else {
            skipped += 1
            return nil
        }
        if event.isTerminal { sawTerminal = true }
        return event
    }
}

/// The chat's REST calls.
public struct ChatAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    func sessions() async throws -> ChatSessionsResponse {
        try await client.get("/api/chat/home/sessions")
    }

    func messages(sessionId: String) async throws -> [ChatStoredMessage] {
        try validatePathId(sessionId, name: "sessionId")
        let response: ChatStoredMessagesResponse = try await client.get("/api/chat/home/sessions/\(sessionId)/messages")
        return response.messages
    }

    func meetingMessages(meetingId: String) async throws -> [ChatStoredMessage] {
        try validatePathId(meetingId, name: "meetingId")
        let response: ChatStoredMessagesResponse = try await client.get("/api/meetings/\(meetingId)/qa/messages")
        return response.messages
    }

    private struct RenameBody: Encodable, Sendable { let title: String }
    private struct Empty: Codable, Sendable {}

    func rename(sessionId: String, title: String) async throws {
        try validatePathId(sessionId, name: "sessionId")
        _ = try await client.patch("/api/chat/home/sessions/\(sessionId)", body: RenameBody(title: title), as: Empty.self)
    }

    func delete(sessionId: String) async throws {
        try validatePathId(sessionId, name: "sessionId")
        do {
            _ = try await client.delete("/api/chat/home/sessions/\(sessionId)", as: Empty.self)
        } catch let error as APIError where error.isNotFound {}
    }

    func deleteMeetingChat(meetingId: String) async throws {
        try validatePathId(meetingId, name: "meetingId")
        do {
            _ = try await client.delete("/api/chat/home/meeting-chats/\(meetingId)", as: Empty.self)
        } catch let error as APIError where error.isNotFound {}
    }

    private struct ConfirmBody: Encodable, Sendable {
        let pendingId: String
        let confirmed: Bool
        /// The card was on screen when the user said yes.
        let letterShown = true
    }

    struct ConfirmResponse: Decodable, Sendable {
        struct Continuation: Decodable, Sendable {
            let state: String
            let message: String
        }
        let success: Bool
        let error: String?
        let continuation: Continuation?
    }

    func confirm(pendingId: String, confirmed: Bool) async throws -> ConfirmResponse {
        try await client.post("/api/chat/confirm-action", body: ConfirmBody(pendingId: pendingId, confirmed: confirmed))
    }

    struct ArtifactResponse: Decodable, Sendable { let fileUrl: String? }

    func artifactURL(id: String) async throws -> URL? {
        try validatePathId(id, name: "artifactId")
        let response: ArtifactResponse = try await client.get("/api/chat/artifacts/\(id)")
        return response.fileUrl.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
    }
}
