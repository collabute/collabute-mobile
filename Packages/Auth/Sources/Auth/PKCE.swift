import Foundation
import CryptoKit

/// Parameters for a single PKCE-protected OAuth exchange.
///
/// The `verifier` stays on the device. Only the `challenge` (SHA-256 of the
/// verifier, base64url) ever leaves via the login URL, and the `state` nonce
/// round-trips through the backend so the callback can be proven not forged.
public struct PKCE: Sendable {
    public let verifier: String
    public let challenge: String
    public let state: String

    public init() {
        self.verifier = Self.randomURLSafeString(byteCount: 32)
        self.challenge = Self.sha256Base64URL(self.verifier)
        self.state = Self.randomURLSafeString(byteCount: 24)
    }

    /// 43-char base64url of 32 random bytes — 256 bits of entropy, within the
    /// RFC 7636 43-128 range.
    private static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
        return Data(bytes).base64URLEncodedString()
    }

    private static func sha256Base64URL(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return Data(digest).base64URLEncodedString()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
