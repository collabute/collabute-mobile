import Foundation
import Security

/// Why stored credentials could not be read. `unavailable` is the device
/// still being locked since boot (a background launch before first unlock):
/// the tokens exist, they just can't be read yet.
public enum TokenStoreError: Error, Sendable, Equatable {
    case unavailable
    case failed(OSStatus)
}

/// Where `AuthService` keeps the session. `KeychainTokenStore` in the app;
/// an in-memory store in tests.
public protocol AuthTokenStore: Sendable {
    func readTokens() throws(TokenStoreError) -> AuthTokens?
    func saveTokens(_ tokens: AuthTokens) throws
    func loadUser() -> AuthUser?
    func saveUser(_ user: AuthUser) throws
    func clear()
}

/// Keychain-backed storage for `AuthTokens` + `AuthUser`.
/// Uses `kSecClassGenericPassword` scoped to the main bundle id, readable
/// after first unlock (background launches need it) and never migrated to
/// another device.
public struct KeychainTokenStore: AuthTokenStore {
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
        try? readTokens()
    }

    public func readTokens() throws(TokenStoreError) -> AuthTokens? {
        guard let data = try readItem(key: tokensKey) else { return nil }
        return try? JSONDecoder.iso.decode(AuthTokens.self, from: data)
    }

    // MARK: - User

    public func saveUser(_ user: AuthUser) throws {
        let data = try JSONEncoder.iso.encode(user)
        try saveItem(key: userKey, data: data)
    }

    public func loadUser() -> AuthUser? {
        guard let data = try? readItem(key: userKey) else { return nil }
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
                [
                    kSecValueData as String: data,
                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                ] as CFDictionary
            )
            if updateStatus != errSecSuccess { throw AuthError.keychain(status: updateStatus) }
            return
        }
        if addStatus != errSecSuccess { throw AuthError.keychain(status: addStatus) }
    }

    private func readItem(key: String) throws(TokenStoreError) -> Data? {
        var query = baseQuery(key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        case errSecInteractionNotAllowed: throw .unavailable
        default: throw .failed(status)
        }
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
