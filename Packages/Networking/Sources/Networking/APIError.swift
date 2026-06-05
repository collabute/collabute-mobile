import Foundation

public struct APIErrorBody: Decodable, Sendable {
    public let error: String?
    public let message: String?
    public let retryAfter: Int?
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
        case .offline: return "You're offline."
        case .unauthorized: return "Your session has expired. Please sign in again."
        case .forbidden: return "You don't have access to this resource."
        case .notFound: return "We couldn't find that."
        case .rateLimited(let retry):
            return retry.map { "Rate limited. Try again in \($0)s." } ?? "Too many requests. Try again shortly."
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
}
