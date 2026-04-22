import Foundation
import SwiftUI
import AuthenticationServices
import Observation
import Networking

public enum AuthState: Sendable, Equatable {
    case signedOut
    case signingIn
    case signedIn(AuthUser)
    case sessionExpired(AuthUser)
}

@Observable
@MainActor
public final class AuthService: NSObject {
    public private(set) var state: AuthState = .signedOut
    public private(set) var lastError: AuthError?

    private let store: KeychainTokenStore
    private var webAuthSession: ASWebAuthenticationSession?
    private var refreshTask: Task<Void, Never>?
    /// In-flight PKCE parameters. Populated at `login()` and consumed by
    /// `handleCallback`; `nil` outside an active login attempt.
    private var pendingPKCE: PKCE?

    public init(store: KeychainTokenStore = .init()) {
        self.store = store
        super.init()
    }

    // MARK: - Startup — rehydrate from Keychain

    public func restore() async {
        guard let tokens = store.loadTokens() else {
            state = .signedOut
            return
        }
        if tokens.isExpired(buffer: 0) && tokens.refreshToken == nil {
            if let user = store.loadUser() {
                state = .sessionExpired(user)
            } else {
                state = .signedOut
            }
            return
        }

        // Always fetch fresh session user on launch so role/plan/name are current.
        do {
            let user = try await fetchSessionUser(token: tokens.accessToken)
            try store.saveUser(user)
            state = .signedIn(user)
            scheduleSilentRefresh(for: tokens)
        } catch {
            if let user = store.loadUser() {
                state = .signedIn(user)
                scheduleSilentRefresh(for: tokens)
            } else {
                state = .signedOut
            }
        }
    }

    // MARK: - Login

    /// Opens OAuth in an ASWebAuthenticationSession and exchanges the returned
    /// one-time code for tokens via PKCE.
    ///
    /// - Parameter provider: `nil` for default SSO, or `"google"` for Continue with Google.
    public func login(provider: String? = nil) async {
        state = .signingIn
        lastError = nil

        let pkce = PKCE()
        pendingPKCE = pkce

        let base = CBEnvironment.apiURL.appendingPathComponent("api/auth/mobile/login")
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
        ]
        if let provider {
            items.append(URLQueryItem(name: "provider", value: provider))
        }
        comps.queryItems = items
        guard let loginURL = comps.url else {
            pendingPKCE = nil
            fail(.unknown("Could not build login URL"))
            return
        }

        do {
            let callbackURL = try await startWebAuth(url: loginURL, scheme: "collabute-mobile")
            try await handleCallback(url: callbackURL)
        } catch let err as AuthError {
            pendingPKCE = nil
            fail(err)
        } catch let err as ASWebAuthenticationSessionError where err.code == .canceledLogin {
            pendingPKCE = nil
            fail(.cancelled)
        } catch {
            pendingPKCE = nil
            fail(.unknown(error.localizedDescription))
        }
    }

    // MARK: - Callback handling (can also be called from onOpenURL)

    /// Handles `collabute-mobile://auth/callback?exchange_code=…&state=…`.
    /// Verifies the state nonce, then POSTs `{exchange_code, code_verifier}` to
    /// the gateway over TLS body — tokens only come back in the response body,
    /// never in a URL.
    public func handleCallback(url: URL) async throws {
        guard url.scheme == "collabute-mobile",
              url.host == "auth",
              url.path == "/callback" else {
            throw AuthError.invalidCallback
        }

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }

        if let error = params["error"] {
            pendingPKCE = nil
            let message = params["message"] ?? "Authentication failed"
            throw AuthError.server(message: "\(error): \(message)")
        }

        guard let pkce = pendingPKCE else {
            // Callback fired with no pending login — either the app was restarted
            // between login and callback, or the link was forged.
            throw AuthError.invalidState
        }
        guard let callbackState = params["state"], callbackState == pkce.state else {
            pendingPKCE = nil
            throw AuthError.invalidState
        }
        guard let exchangeCode = params["exchange_code"], !exchangeCode.isEmpty else {
            pendingPKCE = nil
            throw AuthError.missingToken
        }

        // One-shot: clear the pending PKCE before we network so a replay of the
        // same callback URL can't re-run this flow.
        pendingPKCE = nil

        let exchange = try await self.exchange(code: exchangeCode, verifier: pkce.verifier)

        let expiresAt = AuthTokens.parseJwtExpiry(exchange.token)
        let tokens = AuthTokens(
            accessToken: exchange.token,
            refreshToken: exchange.refreshToken,
            expiresIn: expiresAt.map { max(0, Int($0.timeIntervalSinceNow)) } ?? 15 * 60,
            expiresAt: expiresAt
        )

        try store.saveTokens(tokens)

        if let user = exchange.user {
            try store.saveUser(user)
            self.state = .signedIn(user)
            scheduleSilentRefresh(for: tokens)
            return
        }

        // Fall back to /api/auth/session if the exchange didn't inline the user.
        do {
            let user = try await fetchSessionUser(token: tokens.accessToken)
            try store.saveUser(user)
            self.state = .signedIn(user)
        } catch {
            self.state = .signedOut
        }
        scheduleSilentRefresh(for: tokens)
    }

    private struct ExchangeResponse: Decodable {
        let token: String
        let refreshToken: String?
        let user: AuthUser?
    }

    private func exchange(code: String, verifier: String) async throws -> ExchangeResponse {
        let url = CBEnvironment.apiURL.appendingPathComponent("api/auth/mobile/exchange")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        struct Body: Encodable {
            let exchange_code: String
            let code_verifier: String
        }
        req.httpBody = try JSONEncoder().encode(Body(exchange_code: code, code_verifier: verifier))

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AuthError.exchangeFailed(status: 0, message: "Missing HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            struct ErrBody: Decodable { let message: String?; let error: String? }
            let msg = (try? JSONDecoder().decode(ErrBody.self, from: data))?.message
                ?? "HTTP \(http.statusCode)"
            throw AuthError.exchangeFailed(status: http.statusCode, message: msg)
        }
        return try JSONDecoder().decode(ExchangeResponse.self, from: data)
    }

    private func fetchSessionUser(token: String) async throws -> AuthUser {
        let url = CBEnvironment.apiURL.appendingPathComponent("api/auth/session")
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw AuthError.unknown("Session fetch failed")
        }
        struct SessionResponse: Decodable {
            let user: AuthUser
        }
        let decoded = try JSONDecoder().decode(SessionResponse.self, from: data)
        return decoded.user
    }

    /// Surface a callback error that came in outside a `login()` task —
    /// typically from `onOpenURL`. Translates unknown errors into `.unknown`.
    public func markCallbackError(_ error: Error) {
        if let authError = error as? AuthError {
            fail(authError)
        } else {
            fail(.unknown(error.localizedDescription))
        }
    }

    // MARK: - Logout

    public func signOut() {
        refreshTask?.cancel()
        refreshTask = nil
        store.clear()
        state = .signedOut
    }

    // MARK: - Session expiry observed elsewhere

    public func markSessionExpired() {
        if case let .signedIn(user) = state {
            state = .sessionExpired(user)
        }
    }

    /// Returns the current bearer access token, or nil if signed out / no token.
    public func currentAccessToken() -> String? {
        store.loadTokens()?.accessToken
    }

    // MARK: - Private

    private func fail(_ error: AuthError) {
        lastError = error
        if case .cancelled = error {
            state = .signedOut
        } else {
            state = .signedOut
        }
    }

    private func scheduleSilentRefresh(for tokens: AuthTokens) {
        refreshTask?.cancel()
        guard let expiresAt = tokens.expiresAt,
              tokens.refreshToken != nil else { return }
        let interval = max(10, expiresAt.timeIntervalSinceNow - 30)
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func refresh() async {
        guard let tokens = store.loadTokens(), let refreshToken = tokens.refreshToken else {
            if let user = store.loadUser() { state = .sessionExpired(user) }
            return
        }

        struct RefreshBody: Codable { let refreshToken: String }
        struct RefreshResponse: Codable {
            let token: String
            let refreshToken: String?
            let user: AuthUser?
        }

        let url = CBEnvironment.apiURL.appendingPathComponent("api/auth/token/refresh")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(RefreshBody(refreshToken: refreshToken))

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                throw AuthError.unknown("Refresh failed")
            }
            let refreshed = try JSONDecoder().decode(RefreshResponse.self, from: data)
            let expiresAt = AuthTokens.parseJwtExpiry(refreshed.token)
            let newTokens = AuthTokens(
                accessToken: refreshed.token,
                refreshToken: refreshed.refreshToken,
                expiresIn: expiresAt.map { max(0, Int($0.timeIntervalSinceNow)) } ?? 7 * 24 * 60 * 60,
                expiresAt: expiresAt
            )
            try store.saveTokens(newTokens)
            if let user = refreshed.user {
                try store.saveUser(user)
                state = .signedIn(user)
            }
            scheduleSilentRefresh(for: newTokens)
        } catch {
            if let user = store.loadUser() {
                state = .sessionExpired(user)
            }
        }
    }

    private func startWebAuth(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: scheme
            ) { callbackURL, error in
                if let error { continuation.resume(throwing: error); return }
                guard let callbackURL else {
                    continuation.resume(throwing: AuthError.invalidCallback); return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            // Ephemeral so sign-out actually clears the WorkOS SSO cookie; also
            // prevents identity hints from leaking between accounts on shared devices.
            session.prefersEphemeralWebBrowserSession = true
            self.webAuthSession = session
            if !session.start() {
                continuation.resume(throwing: AuthError.unknown("Could not start web auth session"))
            }
        }
    }

}

extension AuthService: ASWebAuthenticationPresentationContextProviding {
    public nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first(where: { $0.activationState == .foregroundActive })
                ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)
            if let keyWindow = scene?.windows.first(where: \.isKeyWindow) {
                return keyWindow
            }
            if let scene { return ASPresentationAnchor(windowScene: scene) }
            return ASPresentationAnchor()
        }
    }
}
