import Foundation
import OSLog

public typealias TokenProvider = @Sendable () async -> String?

/// What the session owner did about a 401: a fresh token to retry with, a
/// definitive rejection (the user must sign in again), or a refresh that
/// could not run right now (offline, gateway down).
public enum TokenRefreshOutcome: Sendable, Equatable {
    case refreshed(String)
    case rejected
    case unavailable
}

/// Called once per request when the gateway answers 401. Receives the token
/// that was rejected so a refresh that already happened is not repeated.
public typealias UnauthorizedHandler = @Sendable (_ rejectedToken: String?) async -> TokenRefreshOutcome

private let apiLog = Logger(subsystem: "com.collabute.mobile", category: "APIClient")

private let pathIdAllowed: CharacterSet = {
    var set = CharacterSet()
    set.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    set.insert(charactersIn: "-._~:@=+!$'()*,")
    return set
}()

/// Validates that a string is safe to embed as one URL path segment: ASCII
/// unreserved characters plus a few sub-delimiters, never `.`/`..`, never a
/// separator, query, fragment, percent escape, whitespace or bidi control.
public func validatePathId(_ id: String, name: String = "id") throws(APIError) {
    guard !id.isEmpty else { throw .invalidParameter("\(name) must not be empty") }
    guard id.utf8.count <= 512 else { throw .invalidParameter("\(name) is too long") }
    guard id != ".", id != ".." else { throw .invalidParameter("\(name) is not a valid segment") }
    guard id.unicodeScalars.allSatisfy({ pathIdAllowed.contains($0) }) else {
        throw .invalidParameter("\(name) contains invalid characters")
    }
}

/// Lightweight API client for the Collabute gateway.
///
/// Responsibilities:
/// - Prepends the base URL from `CBEnvironment.apiURL`.
/// - Injects `Authorization: Bearer <token>` via the async provider.
/// - On 401, asks the session owner for a fresh token once and retries.
/// - Retries idempotent requests (GET, PUT, DELETE) on transient failures.
/// - Maps HTTP status codes into `APIError`.
/// - Unwraps the `{ success: true, data: T }` envelope used by most backend
///   services (falls back to raw JSON when absent).
public actor APIClient {
    public nonisolated static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private let baseURL: URL
    private let session: URLSession
    private let tokenProvider: TokenProvider
    private let unauthorizedHandler: UnauthorizedHandler?
    private let maxTransientRetries: Int
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        baseURL: URL = CBEnvironment.apiURL,
        session: URLSession = APIClient.defaultSession,
        tokenProvider: @escaping TokenProvider,
        unauthorizedHandler: UnauthorizedHandler? = nil,
        maxTransientRetries: Int = 2
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
        self.unauthorizedHandler = unauthorizedHandler
        self.maxTransientRetries = max(0, maxTransientRetries)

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

    /// Joins the base URL and a caller path that may carry a query string.
    /// String concatenation, not `appendingPathComponent`, which would
    /// percent-encode the `?`.
    static func makeURL(base: URL, path: String) -> URL? {
        let baseString = base.absoluteString.hasSuffix("/")
            ? String(base.absoluteString.dropLast())
            : base.absoluteString
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard !normalizedPath.hasPrefix("//"), let url = URL(string: baseString + normalizedPath),
              url.host == base.host, url.scheme == base.scheme else { return nil }
        return url
    }

    static func isIdempotent(_ method: String) -> Bool {
        ["GET", "HEAD", "PUT", "DELETE"].contains(method)
    }

    /// Exponential backoff with jitter: ~0.5s, ~1s, ~2s.
    static func retryDelay(attempt: Int) -> Duration {
        let base = 0.5 * pow(2.0, Double(max(0, attempt - 1)))
        return .milliseconds(Int((base + Double.random(in: 0..<0.25)) * 1000))
    }

    private func request<Body: Encodable, T: Decodable>(
        method: String,
        path: String,
        body: Body?
    ) async throws -> T {
        guard let url = Self.makeURL(base: baseURL, path: path) else {
            throw APIError.invalidParameter("Invalid API route")
        }
        let logPath = Self.redactedLogPath(url.path)
        let bodyData = try body.map { try encoder.encode($0) }
        let retriesAllowed = Self.isIdempotent(method) ? maxTransientRetries : 0

        var token = await tokenProvider()
        var triedRefresh = false
        var attempt = 0

        while true {
            if Task.isCancelled { throw APIError.cancelled }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bodyData {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData
            }
            if let token {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            // Route path only: never the query, fragment, headers or body
            // (auth endpoints return bearer tokens in the response envelope).
            apiLog.debug("\(method, privacy: .public) \(logPath, privacy: .public) (auth: \(token != nil ? "yes" : "no", privacy: .public))")

            let data: Data
            let http: HTTPURLResponse
            do {
                let (responseData, response) = try await session.data(for: req)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw APIError.server(status: 0, message: "Missing HTTP response")
                }
                data = responseData
                http = httpResponse
            } catch {
                let mapped = APIError.from(transportError: error)
                if mapped.isTransient, attempt < retriesAllowed {
                    attempt += 1
                    apiLog.info("Retrying \(method, privacy: .public) \(logPath, privacy: .public) after \(mapped.diagnosticMessage, privacy: .public)")
                    try await Self.sleep(Self.retryDelay(attempt: attempt))
                    continue
                }
                if mapped != .cancelled {
                    apiLog.error("\(method, privacy: .public) \(logPath, privacy: .public) failed: \(mapped.diagnosticMessage, privacy: .public)")
                }
                throw mapped
            }

            apiLog.debug("Response \(http.statusCode, privacy: .public) for \(logPath, privacy: .public)")

            if http.statusCode == 401, !triedRefresh, let unauthorizedHandler {
                triedRefresh = true
                switch await unauthorizedHandler(token) {
                case .refreshed(let fresh):
                    token = fresh
                    continue
                case .rejected:
                    throw APIError.unauthorized
                case .unavailable:
                    throw APIError.transport("session refresh unavailable")
                }
            }

            if let error = Self.error(
                status: http.statusCode,
                data: data,
                retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After")
            ) {
                if error.isTransient, attempt < retriesAllowed {
                    attempt += 1
                    try await Self.sleep(Self.retryDelay(attempt: attempt))
                    continue
                }
                throw error
            }

            do {
                return try decode(T.self, from: data)
            } catch {
                apiLog.error("Decoding failed for \(logPath, privacy: .public): \(Self.decodingSummary(error), privacy: .public)")
                throw APIError.decoding(Self.decodingSummary(error))
            }
        }
    }

    private static func sleep(_ duration: Duration) async throws {
        do {
            try await Task.sleep(for: duration)
        } catch {
            throw APIError.cancelled
        }
    }

    /// 204 and empty 200 bodies decode as `{}`, so `Empty`-style responses work.
    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let payload = data.isEmpty ? Data("{}".utf8) : data
        if let envelope = try? decoder.decode(Envelope<T>.self, from: payload),
           envelope.success, let inner = envelope.data {
            return inner
        }
        return try decoder.decode(T.self, from: payload)
    }

    /// Which field failed and how, without any response values.
    static func decodingSummary(_ error: Error) -> String {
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

    static func redactedLogPath(_ path: String) -> String {
        var trimmed = path
        if let queryStart = trimmed.firstIndex(of: "?") {
            trimmed = String(trimmed[..<queryStart])
        }
        if let fragmentStart = trimmed.firstIndex(of: "#") {
            trimmed = String(trimmed[..<fragmentStart])
        }
        return trimmed.isEmpty ? "/" : trimmed
    }

    /// Maps a non-2xx status. The message comes from the JSON error body only,
    /// never raw response text, and is capped.
    static func error(status: Int, data: Data, retryAfterHeader: String?) -> APIError? {
        guard !(200..<300).contains(status) else { return nil }
        let body = try? JSONDecoder().decode(APIErrorBody.self, from: data)
        switch status {
        case 401: return .unauthorized
        case 403: return .forbidden
        case 404: return .notFound
        case 429:
            let header = retryAfterHeader.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            return .rateLimited(retryAfter: body?.retryAfter ?? header)
        default:
            let message = (body?.message ?? body?.error).map { String($0.prefix(200)) } ?? "HTTP \(status)"
            return .server(status: status, message: message)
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
