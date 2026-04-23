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
        case .notFound: return "Not found."
        case .rateLimited(let retry):
            return retry.map { "Rate limited. Try again in \($0)s." } ?? "Too many requests. Try again shortly."
        case .server(let status, let message): return "Server error (\(status)): \(message)"
        case .decoding(let m): return "Could not decode response: \(m)"
        case .invalidURL: return "Invalid URL."
        case .transport(let m): return "Network error: \(m)"
        case .cancelled: return "Request cancelled."
        case .invalidParameter(let m): return "Invalid parameter: \(m)"
        }
    }
}
