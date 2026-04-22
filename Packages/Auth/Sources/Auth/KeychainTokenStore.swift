import Foundation
import Security

/// Keychain-backed storage for `AuthTokens` + `AuthUser`.
/// Uses `kSecClassGenericPassword` scoped to the main bundle id.
public struct KeychainTokenStore: Sendable {
    private let service: String
    private let tokensKey = "auth.tokens"
    private let userKey = "auth.user"

    public init(service: String = Bundle.main.bundleIdentifier ?? "com.collabute.mobile") {
        self.service = service
    }

    // MARK: - Tokens

    public func saveTokens(_ tokens: AuthTokens) throws {
        let data = try JSONEncoder.iso.encode(tokens)
        try saveItem(key: tokensKey, data: data)
    }

    public func loadTokens() -> AuthTokens? {
        guard let data = loadItem(key: tokensKey) else { return nil }
        return try? JSONDecoder.iso.decode(AuthTokens.self, from: data)
    }

    // MARK: - User

    public func saveUser(_ user: AuthUser) throws {
        let data = try JSONEncoder.iso.encode(user)
        try saveItem(key: userKey, data: data)
    }

    public func loadUser() -> AuthUser? {
        guard let data = loadItem(key: userKey) else { return nil }
        return try? JSONDecoder.iso.decode(AuthUser.self, from: data)
    }

    // MARK: - Clear

    public func clear() {
        deleteItem(key: tokensKey)
        deleteItem(key: userKey)
    }

    // MARK: - Private

    private func baseQuery(key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    private func saveItem(key: String, data: Data) throws {
        var query = baseQuery(key: key)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(query as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            let updateStatus = SecItemUpdate(
                baseQuery(key: key) as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            if updateStatus != errSecSuccess { throw AuthError.keychain(status: updateStatus) }
            return
        }
        if addStatus != errSecSuccess { throw AuthError.keychain(status: addStatus) }
    }

    private func loadItem(key: String) -> Data? {
        var query = baseQuery(key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteItem(key: String) {
        SecItemDelete(baseQuery(key: key) as CFDictionary)
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
