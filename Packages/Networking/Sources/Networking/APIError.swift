import Foundation

public struct APIErrorBody: Decodable, Sendable {
    public let error: String?
    public let message: String?
    public let retryAfter: Int?

    private enum CodingKeys: String, CodingKey { case error, message, retryAfter }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        error = Self.text(container, .error)
        message = Self.text(container, .message)
        retryAfter = (try? container.decode(Int.self, forKey: .retryAfter))
            ?? (try? container.decode(String.self, forKey: .retryAfter)).flatMap { Int($0) }
    }

    /// NestJS sends `message` as a string, or as an array of validation errors.
    private static func text(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        if let value = try? container.decode(String.self, forKey: key) { return value }
        if let values = try? container.decode([String].self, forKey: key), !values.isEmpty {
            return values.joined(separator: "; ")
        }
        return nil
    }
}

public enum APIError: Error, Sendable, Equatable {
    case offline
    case unauthorized
    case forbidden
    case notFound
    case rateLimited(retryAfter: Int?)
    case server(status: Int, message: String)
    case decoding(String)
    case invalidURL
    case transport(String)
    case cancelled
    case invalidParameter(String)

    public var isUnauthorized: Bool { if case .unauthorized = self { return true } else { return false } }
    public var isNotFound: Bool { if case .notFound = self { return true } else { return false } }

    public var userMessage: String {
        switch self {
        case .offline: return "You're offline. Check your connection and try again."
        case .unauthorized: return "Your session has expired. Please sign in again."
        case .forbidden: return "You don't have access to this."
        case .notFound: return "We couldn't find that."
        case .rateLimited(let retry):
            return retry.map { "Too many requests. Try again in \($0)s." } ?? "Too many requests. Try again shortly."
        case .server(let status, _) where (500...599).contains(status):
            return "Collabute is having trouble right now. Please try again."
        case .server: return "Something went wrong. Please try again."
        case .decoding: return "Something looked different than expected. Please try again."
        case .invalidURL: return "Invalid URL."
        case .transport: return "Network connection failed. Please try again."
        case .cancelled: return "Request cancelled."
        case .invalidParameter: return "Please check the details and try again."
        }
    }

    public var diagnosticMessage: String {
        switch self {
        case .offline: return "offline"
        case .unauthorized: return "unauthorized"
        case .forbidden: return "forbidden"
        case .notFound: return "not found"
        case .rateLimited(let retry): return retry.map { "rate limited retryAfter=\($0)" } ?? "rate limited"
        case .server(let status, let message): return "server \(status): \(message)"
        case .decoding(let message): return "decoding: \(message)"
        case .invalidURL: return "invalid URL"
        case .transport(let message): return "transport: \(message)"
        case .cancelled: return "cancelled"
        case .invalidParameter(let message): return "invalid parameter: \(message)"
        }
    }

    /// Maps a thrown transport error. Cancellation stays cancellation, so a
    /// view that goes away never shows a network error.
    public static func from(transportError error: Error) -> APIError {
        if let apiError = error as? APIError { return apiError }
        if error is CancellationError { return .cancelled }
        guard let urlError = error as? URLError else { return .transport("unexpected error") }
        switch urlError.code {
        case .cancelled:
            return .cancelled
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return .offline
        case .timedOut:
            return .transport("timed out")
        case .networkConnectionLost:
            return .transport("connection lost")
        case .cannotFindHost, .dnsLookupFailed:
            return .transport("host lookup failed")
        case .cannotConnectToHost:
            return .transport("cannot connect")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
             .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
            return .transport("secure connection failed")
        default:
            return .transport("URLError \(urlError.code.rawValue)")
        }
    }

    /// Transient failures worth one more try for an idempotent request.
    var isTransient: Bool {
        switch self {
        case .transport(let reason): return reason != "secure connection failed"
        case .server(let status, _): return [502, 503, 504].contains(status)
        default: return false
        }
    }
}
