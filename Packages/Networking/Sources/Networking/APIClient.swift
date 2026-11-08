import Foundation
import OSLog

public typealias TokenProvider = @Sendable () async -> String?

private let apiLog = Logger(subsystem: "com.collabute.mobile", category: "APIClient")

/// Validates that a string is safe to embed as a URL path segment.
/// Rejects empty strings and any containing path separators or control chars.
public func validatePathId(_ id: String, name: String = "id") throws(APIError) {
    guard !id.isEmpty else { throw .invalidParameter("\(name) must not be empty") }
    let invalid = CharacterSet(charactersIn: "/\\?#%\t\n\r")
    guard id.rangeOfCharacter(from: invalid) == nil else {
        throw .invalidParameter("\(name) contains invalid characters")
    }
}

/// Lightweight API client for the Collabute gateway.
///
/// Responsibilities:
/// - Prepends the base URL from `CBEnvironment.apiURL`.
/// - Injects `Authorization: Bearer <token>` via the async provider.
/// - Maps HTTP status codes into `APIError`.
/// - Unwraps the `{ success: true, data: T }` envelope used by most backend
///   services (falls back to raw JSON when absent).
public actor APIClient {
    public nonisolated static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private let baseURL: URL
    private let session: URLSession
    private let tokenProvider: TokenProvider
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        baseURL: URL = CBEnvironment.apiURL,
        session: URLSession = APIClient.defaultSession,
        tokenProvider: @escaping TokenProvider
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            if let s = try? container.decode(String.self) {
                if let d = ISO8601DateFormatter.cbWithFractionalSeconds.date(from: s) { return d }
                if let d = ISO8601DateFormatter.cbPlain.date(from: s) { return d }
            }
            if let ts = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: ts)
            }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unrecognized date format"
            )
        }
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }

    // MARK: - Public surface

    public func get<T: Decodable & Sendable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await request(method: "GET", path: path, body: Optional<Empty>.none)
    }

    public func post<Body: Encodable & Sendable, T: Decodable & Sendable>(
        _ path: String, body: Body, as type: T.Type = T.self
    ) async throws -> T {
        try await request(method: "POST", path: path, body: body)
    }

    public func delete<T: Decodable & Sendable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await request(method: "DELETE", path: path, body: Optional<Empty>.none)
    }

    public func patch<Body: Encodable & Sendable, T: Decodable & Sendable>(
        _ path: String, body: Body, as type: T.Type = T.self
    ) async throws -> T {
        try await request(method: "PATCH", path: path, body: body)
    }

    public func put<Body: Encodable & Sendable, T: Decodable & Sendable>(
        _ path: String, body: Body, as type: T.Type = T.self
    ) async throws -> T {
        try await request(method: "PUT", path: path, body: body)
    }

    // MARK: - Internals

    private struct Empty: Encodable {}

    private func request<Body: Encodable, T: Decodable>(
        method: String,
        path: String,
        body: Body?
    ) async throws -> T {
        // Use string concatenation rather than URL.appendingPathComponent,
        // which treats its argument as a single path segment and would
        // percent-encode `?` in query strings (yielding a spurious 404).
        let baseString = baseURL.absoluteString.hasSuffix("/")
            ? String(baseURL.absoluteString.dropLast())
            : baseURL.absoluteString
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: baseString + normalizedPath) else {
            throw APIError.invalidParameter("Invalid API route")
        }
        let logPath = Self.redactedLogPath(normalizedPath)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = await tokenProvider()
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body = body {
            req.httpBody = try encoder.encode(body)
        }

        // Log route path only — never full URL, query, fragment, or body
        // (auth endpoints return bearer tokens in the response envelope).
        apiLog.debug("\(method) \(logPath, privacy: .public) (auth: \(token != nil ? "yes" : "no", privacy: .public))")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet
                                           || urlError.code == .networkConnectionLost {
            apiLog.error("Network offline: \(logPath, privacy: .public)")
            throw APIError.offline
        } catch {
            apiLog.error("Transport error on \(logPath, privacy: .public): \(error.localizedDescription, privacy: .private)")
            throw APIError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: 0, message: "Missing HTTP response")
        }

        apiLog.debug("Response \(http.statusCode, privacy: .public) for \(logPath, privacy: .public)")

        try mapError(status: http.statusCode, data: data)

        // Unwrap `{ success: true, data: T }` envelope when present.
        if let envelope = try? decoder.decode(Envelope<T>.self, from: data),
           envelope.success, let inner = envelope.data {
            return inner
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            apiLog.error("Decoding failed for \(logPath, privacy: .public): \(Self.decodingSummary(error), privacy: .public)")
            throw APIError.decoding(String(describing: error))
        }
    }

    /// Which field failed and how, without any response values.
    private static func decodingSummary(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return "not a DecodingError" }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context): return "missing key \(key.stringValue) at \(path(context))"
        case .typeMismatch(let type, let context): return "expected \(type) at \(path(context))"
        case .valueNotFound(let type, let context): return "null \(type) at \(path(context))"
        case .dataCorrupted(let context): return "bad value at \(path(context))"
        @unknown default: return "unknown decoding error"
        }
    }

    private static func redactedLogPath(_ path: String) -> String {
        var trimmed = path
        if let queryStart = trimmed.firstIndex(of: "?") {
            trimmed = String(trimmed[..<queryStart])
        }
        if let fragmentStart = trimmed.firstIndex(of: "#") {
            trimmed = String(trimmed[..<fragmentStart])
        }
        return trimmed.isEmpty ? "/" : trimmed
    }

    private func mapError(status: Int, data: Data) throws {
        guard !(200..<300).contains(status) else { return }
        let body = try? decoder.decode(APIErrorBody.self, from: data)
        switch status {
        case 401: throw APIError.unauthorized
        case 403: throw APIError.forbidden
        case 404: throw APIError.notFound
        case 429: throw APIError.rateLimited(retryAfter: body?.retryAfter)
        default:
            let msg = body?.message ?? body?.error ?? String(data: data, encoding: .utf8) ?? "HTTP \(status)"
            throw APIError.server(status: status, message: msg)
        }
    }
}

/// Generic wrapper for `{ success, data }` responses.
private struct Envelope<T: Decodable>: Decodable {
    let success: Bool
    let data: T?
}

private extension ISO8601DateFormatter {
    // ISO8601DateFormatter's .date(from:) is documented thread-safe.
    // nonisolated(unsafe) opts out of Swift 6 concurrency checks for this read-only
    // shared instance.
    nonisolated(unsafe) static let cbWithFractionalSeconds: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let cbPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
