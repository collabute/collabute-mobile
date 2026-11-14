import Foundation

public enum UserFacingError {
    public static let generic = "Something went wrong. Please try again."

    public static func message(for error: Error, fallback: String = UserFacingError.generic) -> String {
        if let apiError = error as? APIError {
            return apiError.userMessage
        }
        if error is CancellationError || error is URLError {
            return APIError.from(transportError: error).userMessage
        }
        return fallback
    }
}

public extension Error {
    var userFacingMessage: String {
        UserFacingError.message(for: self)
    }
}
