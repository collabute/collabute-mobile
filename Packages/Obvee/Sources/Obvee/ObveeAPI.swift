import Foundation
import Networking

/// The gateway and meeting-service calls Obvee makes, as on desktop
/// (`realtime-voice-client.ts`, `voice-agent-client.ts`).
public struct ObveeAPI: Sendable {
    public typealias TokenProvider = @Sendable () async -> String?

    let client: APIClient
    let tokenProvider: TokenProvider
    let unauthorizedHandler: UnauthorizedHandler?
    let baseURL: URL

    public init(
        client: APIClient,
        baseURL: URL = CBEnvironment.apiURL,
        tokenProvider: @escaping TokenProvider,
        unauthorizedHandler: UnauthorizedHandler? = nil
    ) {
        self.client = client
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.unauthorizedHandler = unauthorizedHandler
    }

    // MARK: - Realtime session

    struct SessionToken: Decodable, Sendable {
        let token: String
        let url: String
        let model: String?
        let voice: String?
        let sessionId: String?
    }

    private struct Empty: Codable, Sendable {}

    /// POST /api/ai/realtime-voice-token: the gateway checks the plan and Obvee
    /// minutes and picks the model and voice. A 402/403 is a billing gate.
    func sessionToken() async throws -> SessionToken {
        let token: SessionToken = try await client.post("/api/ai/realtime-voice-token", body: Empty())
        guard let url = URL(string: token.url), Self.isAllowedRealtime(url) else {
            throw APIError.invalidURL
        }
        return token
    }

    /// Only wss to the AI Gateway or Collabute, like desktop's isAllowedRealtimeUrl.
    static func isAllowedRealtime(_ url: URL) -> Bool {
        guard url.scheme == "wss", let host = url.host?.lowercased() else { return false }
        return host == "ai-gateway.vercel.sh" || host == "collabute.ai" || host.hasSuffix(".collabute.ai")
            || host == "collabute.com" || host.hasSuffix(".collabute.com")
    }

    private struct UsageBody: Encodable, Sendable {
        let sessionId: String
        let seq: Int
        let seconds: Int
    }

    struct UsageResult: Decodable, Sendable {
        let exhausted: Bool?
        let allowed: Bool?
        let remainingSeconds: Double?
    }

    /// POST /api/ai/realtime-voice-usage: seconds of the open session (0…60).
    /// The gateway bills each (sessionId, seq) once.
    func reportUsage(sessionId: String, seq: Int, seconds: Int) async -> UsageResult? {
        try? await client.post(
            "/api/ai/realtime-voice-usage",
            body: UsageBody(sessionId: sessionId, seq: max(0, seq), seconds: min(60, max(0, seconds)))
        )
    }

    // MARK: - Agent turns

    /// One event of POST /api/chat/voice-turn (desktop `VoiceTurnEvent`).
    struct TurnEvent: Decodable, Sendable {
        struct Confirmation: Decodable, Sendable {
            let pendingId: String
            let kind: String?
        }

        let type: String
        let conversationId: String?
        let text: String?
        let spoken: String?
        let error: String?
        let confirmation: Confirmation?
    }

    private struct TurnBody: Encodable, Sendable {
        let transcript: String
        let conversationId: String?
        /// Live audio is metered per session, not per turn.
        let audioDurationMs = 0
        /// A live session speaks the early `answer` itself.
        let live = true
        let timezone = TimeZone.current.identifier
    }

    /// Flow's agent works on a request; events stream back as SSE.
    func voiceTurn(_ request: String, conversationId: String?) -> AsyncThrowingStream<TurnEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let httpBody = try JSONEncoder().encode(TurnBody(transcript: request, conversationId: conversationId))
                    let (bytes, http) = try await openAuthorizedStream(
                        session: .shared,
                        tokenProvider: tokenProvider,
                        unauthorizedHandler: unauthorizedHandler
                    ) { token in
                        var urlRequest = URLRequest(url: baseURL.appending(path: "/api/chat/voice-turn"))
                        urlRequest.httpMethod = "POST"
                        urlRequest.timeoutInterval = 300
                        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                        urlRequest.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Collabute-Timezone")
                        urlRequest.httpBody = httpBody
                        return urlRequest
                    }
                    if !(200..<300).contains(http.statusCode) {
                        switch http.statusCode {
                        case 401: throw APIError.unauthorized
                        case 402, 403: throw ObveeError.minutesOrPlan
                        default: throw APIError.server(status: http.statusCode, message: "Voice turn failed")
                        }
                    }
                    var parser = TurnEventParser()
                    for try await line in bytes.lines {
                        if let event = parser.feed(line) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct ConfirmBody: Encodable, Sendable {
        let pendingId: String
        let confirmed: Bool
        /// The phone doesn't show the email letter, so Gmail sends stay with the user.
        let letterShown = false
    }

    struct ConfirmResult: Decodable, Sendable {
        struct Continuation: Decodable, Sendable {
            let state: String
            let message: String?
        }
        let success: Bool
        let error: String?
        let continuation: Continuation?
    }

    func confirm(pendingId: String, approve: Bool) async throws -> ConfirmResult {
        try await client.post("/api/chat/confirm-action", body: ConfirmBody(pendingId: pendingId, confirmed: approve))
    }
}

/// Server-sent events from /api/chat/voice-turn: `data:` lines are joined
/// until they decode as one `TurnEvent`; a blank line drops a partial one.
struct TurnEventParser {
    private var data = ""
    private let decoder = JSONDecoder()

    mutating func feed(_ line: String) -> ObveeAPI.TurnEvent? {
        if line.hasPrefix("data:") {
            data += (data.isEmpty ? "" : "\n") + line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let event = try? decoder.decode(ObveeAPI.TurnEvent.self, from: Data(data.utf8)) else { return nil }
            data = ""
            return event
        }
        if line.isEmpty { data = "" }
        return nil
    }
}

enum ObveeError: LocalizedError {
    case minutesOrPlan
    case microphoneDenied
    case connectionFailed

    var errorDescription: String? {
        switch self {
        case .minutesOrPlan: return "You're out of Obvee minutes, or your plan doesn't include Obvee."
        case .microphoneDenied: return "Obvee needs the microphone. Turn it on in Settings › Collabute."
        case .connectionFailed: return "Couldn't reach Obvee. Try again."
        }
    }
}
