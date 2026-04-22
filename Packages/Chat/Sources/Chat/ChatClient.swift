import Foundation
import Networking

public typealias ChatTokenProvider = @Sendable () async -> String?

/// Streams `POST /api/chat/stream` — SSE wire format, `data: {json}\n` lines.
///
/// Mirrors desktop `src/main/services/api/chat-client.ts`:
/// - One `POST` per user turn
/// - Request body includes `{ message, parts, meetingId?, conversationId?, retrieval }`
/// - Response is `text/event-stream`; each `data:` line is a JSON
///   `ChatStreamEvent` (chunk / done / error / tool_call / …)
/// - `URLSession.bytes(for:)` gives us an async line iterator we feed through
///   a prefix parser, then `JSONDecoder` on the payload.
///
/// **Cancellation:** each call returns an `AsyncThrowingStream` — cancelling
/// the iterating `Task` cancels the underlying URL task via `onTermination`.
public final class ChatClient: Sendable {
    public enum Endpoint: Sendable, Hashable {
        case general
        case meeting(id: String)
        case task(id: String)

        var path: String {
            switch self {
            case .general:        return "/api/chat/stream"
            case .meeting:        return "/api/chat/stream"          // meetingId in body
            case .task(let id):
            // Validate taskId before interpolation to prevent path manipulation.
            let invalid = CharacterSet(charactersIn: "/\\?#%\t\n\r")
            guard id.rangeOfCharacter(from: invalid) == nil else {
                return "/api/tasks/invalid/ai/stream"
            }
            return "/api/tasks/\(id)/ai/stream"
            }
        }
    }

    private let baseURL: URL
    private let session: URLSession
    private let tokenProvider: ChatTokenProvider
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        baseURL: URL = CBEnvironment.apiURL,
        session: URLSession = .shared,
        tokenProvider: @escaping ChatTokenProvider
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    /// Stream a chat completion. Caller iterates the returned
    /// `AsyncThrowingStream<ChatStreamEvent, Error>`.
    public func stream(request: ChatRequest, to endpoint: Endpoint) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream<ChatStreamEvent, Error> { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish(throwing: CancellationError())
                    return
                }
                do {
                    try await self.performStream(
                        request: request,
                        endpoint: endpoint,
                        continuation: continuation
                    )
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

    // MARK: - Private

    private func performStream(
        request: ChatRequest,
        endpoint: Endpoint,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        // Inject entity IDs appropriate for the endpoint.
        var body = request
        switch endpoint {
        case .general: break
        case .meeting(let id): body.meetingId = id
        case .task(let id): body.taskId = id
        }

        var urlReq = URLRequest(url: baseURL.appendingPathComponent(endpoint.path))
        urlReq.httpMethod = "POST"
        urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        if let token = await tokenProvider() {
            urlReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        urlReq.httpBody = try encoder.encode(body)

        let (bytes, response) = try await session.bytes(for: urlReq)

        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: 0, message: "No HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            // Drain to get body for error message.
            var message = "HTTP \(http.statusCode)"
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            if let s = String(data: data, encoding: .utf8), !s.isEmpty {
                message += ": " + s
            }
            if http.statusCode == 401 { throw APIError.unauthorized }
            throw APIError.server(status: http.statusCode, message: message)
        }

        // Iterate newline-delimited lines. `URLSession.bytes` gives us an
        // `AsyncLineSequence` via `.lines`, which is exactly the SSE framing
        // we need (empty lines separate events).
        for try await rawLine in bytes.lines {
            if Task.isCancelled { break }

            let line = rawLine
            if line.isEmpty { continue }
            if line.hasPrefix(":") { continue }  // SSE comment

            if line.hasPrefix("data: ") {
                let jsonText = String(line.dropFirst(6))
                guard let data = jsonText.data(using: .utf8),
                      let wire = try? decoder.decode(ChatStreamWireEvent.self, from: data),
                      let event = wire.toEvent()
                else { continue }

                continuation.yield(event)
                if case .done = event { return }
                if case .error = event { return }
            }
            // Any other prefix (e.g. `event:` or `id:`) is ignored — backend only
            // emits `data:` lines. Noisy lines are silently dropped.
        }
    }
}
