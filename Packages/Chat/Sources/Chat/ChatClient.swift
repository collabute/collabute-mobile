import Foundation
import Networking

/// Server-sent events from the chat endpoints: `data: {json}` lines, with
/// `:` comment lines as keepalives (meeting-service sends one every 15 s).
public struct ChatClient: Sendable {
    public typealias TokenProvider = @Sendable () async -> String?

    private let baseURL: URL
    private let tokenProvider: TokenProvider
    private let session: URLSession

    public init(baseURL: URL = CBEnvironment.apiURL, tokenProvider: @escaping TokenProvider) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    func stream<Body: Encodable & Sendable>(path: String, body: Body) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let token = await tokenProvider() else { throw APIError.unauthorized }
                    var request = URLRequest(url: baseURL.appending(path: path))
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Collabute-Timezone")
                    request.httpBody = try JSONEncoder().encode(body)

                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        switch http.statusCode {
                        case 401: throw APIError.unauthorized
                        case 403: throw APIError.forbidden
                        case 429: throw APIError.rateLimited(retryAfter: nil)
                        default: throw APIError.server(status: http.statusCode, message: "Chat request failed")
                        }
                    }

                    let decoder = JSONDecoder()
                    var data = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix(":") { continue }
                        if line.hasPrefix("data:") {
                            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            data += data.isEmpty ? payload : "\n" + payload
                            // Meeting-service writes one JSON object per data line.
                            if let event = try? decoder.decode(ChatStreamEvent.self, from: Data(data.utf8)) {
                                continuation.yield(event)
                                data = ""
                                if event.type == "done" || event.type == "error" { break }
                            }
                        } else if line.isEmpty {
                            data = ""
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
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
        return response.fileUrl.flatMap(URL.init(string:))
    }
}
