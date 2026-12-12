import Foundation

public struct AuthUser: Codable, Sendable, Hashable {
    public let id: String
    public let email: String
    public let name: String?
    public let organizationId: String?
    public let organizationName: String?
    public let needsOnboarding: Bool?
    public let needsPersonalOnboarding: Bool?
    public let role: String?
    public let plan: String?
    public let permissions: [String]?

    public init(
        id: String, email: String, name: String? = nil,
        organizationId: String? = nil, organizationName: String? = nil,
        needsOnboarding: Bool? = nil, needsPersonalOnboarding: Bool? = nil,
        role: String? = nil, plan: String? = nil, permissions: [String]? = nil
    ) {
        self.id = id; self.email = email; self.name = name
        self.organizationId = organizationId; self.organizationName = organizationName
        self.needsOnboarding = needsOnboarding
        self.needsPersonalOnboarding = needsPersonalOnboarding
        self.role = role; self.plan = plan; self.permissions = permissions
    }
}

public struct AuthTokens: Codable, Sendable, Hashable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int
    public let expiresAt: Date?

    public init(accessToken: String, refreshToken: String?, expiresIn: Int, expiresAt: Date?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.expiresAt = expiresAt
    }

    /// Tokens just received from the gateway. The expiry is measured on this
    /// device's clock: the JWT's lifetime (`exp - iat`, both server time)
    /// added to `receivedAt`, so a device clock that is minutes off neither
    /// expires every token on arrival nor keeps a dead one alive. Without
    /// usable claims the token is trusted for 15 minutes at most.
    public static func issued(
        accessToken: String,
        refreshToken: String?,
        receivedAt: Date = Date(),
        defaultLifetime: TimeInterval = 15 * 60
    ) -> AuthTokens {
        let claims = parseJwtClaims(accessToken)
        let lifetime: TimeInterval
        if let exp = claims?.exp, let iat = claims?.iat, exp > iat {
            lifetime = exp - iat
        } else if let exp = claims?.exp {
            lifetime = min(max(0, exp - receivedAt.timeIntervalSince1970), defaultLifetime)
        } else {
            lifetime = defaultLifetime
        }
        return AuthTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresIn: Int(lifetime),
            expiresAt: receivedAt.addingTimeInterval(lifetime)
        )
    }

    /// Returns true if the access token is expired or within `buffer` of expiring.
    public func isExpired(buffer: TimeInterval = 30, now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return now.addingTimeInterval(buffer) >= expiresAt
    }

    /// Parse the `exp` claim out of a JWT. Returns `nil` on any failure.
    /// A scheduling hint only: the gateway is authoritative about validity.
    public static func parseJwtExpiry(_ token: String) -> Date? {
        parseJwtClaims(token)?.exp.map { Date(timeIntervalSince1970: $0) }
    }

    struct Claims: Decodable {
        let exp: TimeInterval?
        let iat: TimeInterval?
    }

    static func parseJwtClaims(_ token: String) -> Claims? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = base64UrlDecode(String(parts[1])) else { return nil }
        return try? JSONDecoder().decode(Claims.self, from: data)
    }

    private static func base64UrlDecode(_ input: String) -> Data? {
        var s = input.replacingOccurrences(of: "-", with: "+")
                     .replacingOccurrences(of: "_", with: "/")
        let pad = s.count % 4
        if pad > 0 { s += String(repeating: "=", count: 4 - pad) }
        return Data(base64Encoded: s)
    }
}

public enum AuthError: Error, Sendable, Equatable {
    case cancelled
    /// `detail` is the callback's route (scheme, host, path, whether a query
    /// or fragment was present). It never includes query values.
    case invalidCallback(detail: String)
    case invalidState
    case missingToken
    case exchangeFailed(status: Int, message: String)
    case server(message: String)
    case keychain(status: OSStatus)
    case unknown(String)

    public var userMessage: String {
        switch self {
        case .cancelled: return "Sign-in was cancelled."
        case .invalidCallback(let detail):
            return "The sign-in link looked malformed (\(detail)). Please try again."
        case .invalidState: return "The sign-in response couldn't be verified. Please try again."
        case .missingToken: return "No session token was returned. Please try again."
        case .exchangeFailed(let status, _) where status == 0:
            return "Couldn't reach Collabute. Check your connection and try again."
        case .exchangeFailed:
            return "Couldn't complete sign-in. Please try again."
        case .server:
            return "Couldn't complete sign-in. Please try again."
        case .keychain: return "Couldn't save your session on this device. Please try again."
        case .unknown: return "Something went wrong. Please try again."
        }
    }
}
