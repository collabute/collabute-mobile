import Foundation
import SwiftUI
import AuthenticationServices
import Observation
import OSLog
import Networking

private let authLog = Logger(subsystem: "com.collabute.mobile", category: "AuthService")

public enum AuthState: Sendable, Equatable {
    /// Tokens are stored but there is no user to show yet (no cached
    /// profile, or the Keychain is locked until first unlock).
    case restoring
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

    private let store: any AuthTokenStore
    private let apiURL: URL
    private let session: URLSession

    /// The session in memory, so a request never waits on a Keychain read.
    private var tokens: AuthTokens?
    private var tokensLoaded = false
    /// Bumped on every sign-in and sign-out. Network work started under an
    /// older generation drops its result instead of resurrecting a session.
    private var generation = 0
    private var lastRefreshAt: Date?
    /// Refreshes that failed without a verdict (offline, 429, 5xx) since the
    /// last success. Each waits twice as long; past the cap the timer stops
    /// and the next request tries again.
    private var transientRefreshFailures = 0
    /// 401s for a token minted seconds ago. The second one ends the session.
    private var freshTokenRejections = 0
    static let maxScheduledRefreshRetries = 5

    private var webAuthSession: ASWebAuthenticationSession?
    private var anchorProvider: AnchorProvider?
    private var refreshTask: Task<Void, Never>?
    private var refreshInFlight: Task<TokenRefreshOutcome, Never>?
    private var restoreInFlight: Task<Void, Never>?
    private var unlockObserver: (any NSObjectProtocol)?
    /// What to go back to when an interactive sign-in fails or is cancelled.
    private var stateBeforeLogin: AuthState = .signedOut
    /// In-flight PKCE parameters. Populated at `login()` and consumed by
    /// `handleCallback`; `nil` outside an active login attempt.
    private var pendingPKCE: PKCE?
    /// A verified callback is being exchanged for tokens.
    private var exchanging = false

    public convenience init(store: KeychainTokenStore = .init()) {
        self.init(tokenStore: store)
    }

    public init(
        tokenStore: any AuthTokenStore,
        apiURL: URL = CBEnvironment.apiURL,
        session: URLSession = APIClient.defaultSession
    ) {
        self.store = tokenStore
        self.apiURL = apiURL
        self.session = session
        super.init()
        loadInitialState()
    }

    /// Reads the Keychain synchronously (both reads are local and take a few
    /// milliseconds), so a signed-in launch draws the tabs on its first frame
    /// instead of LoginScreen. `restore()` then does the network work.
    private func loadInitialState() {
        #if DEBUG
        if let fake = Self.devFakeState {
            state = fake
            return
        }
        #endif
        let stored: AuthTokens?
        do {
            stored = try store.readTokens()
        } catch .unavailable {
            state = .restoring
            return
        } catch {
            return
        }
        tokensLoaded = true
        tokens = stored
        guard stored != nil else { return }
        state = store.loadUser().map { .signedIn($0) } ?? .restoring
    }

    #if DEBUG
    /// Debug builds only: CB_DEV_FAKE_SESSION=1 shows the signed-in UI with a
    /// placeholder user and no tokens, for looking at screens in the simulator;
    /// =expired shows the same user with the session-expired prompt.
    private static var devFakeState: AuthState? {
        let user = AuthUser(id: "dev", email: "dev@collabute.ai", name: "Dev Preview")
        switch ProcessInfo.processInfo.environment["CB_DEV_FAKE_SESSION"] {
        case "1": return .signedIn(user)
        case "expired": return .sessionExpired(user)
        default: return nil
        }
    }
    #endif

    public var isAwaitingCallback: Bool {
        pendingPKCE != nil
    }

    /// A sign-in started from a signed-in or expired session: the app keeps
    /// its screens mounted underneath instead of going back to LoginScreen.
    public var isReauthenticating: Bool {
        guard case .signingIn = state else { return false }
        switch stateBeforeLogin {
        case .signedIn, .sessionExpired: return true
        case .signedOut, .signingIn, .restoring: return false
        }
    }

    public nonisolated static func isAuthCallbackURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "collabute-mobile",
              url.user == nil, url.password == nil, url.port == nil else {
            return false
        }
        // iOS hands this URL back in more than one shape: `://auth/callback`,
        // a triple slash, a single slash, or no slash at all. A fragment does
        // not make it a different route. The exchange code and state are read
        // from the query, then the fragment.
        return callbackRoute(url) == "auth/callback"
    }

    /// `auth/callback`, whether the host is `auth` and the path is `/callback`,
    /// or the host was folded into the path.
    nonisolated static func callbackRoute(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if host.isEmpty { return path }
        if path.isEmpty { return host }
        return "\(host)/\(path)"
    }

    /// Query parameters, with anything the redirect parked in the fragment
    /// (`#exchange_code=…&state=…`) filled in only for keys the query omitted.
    nonisolated static func callbackParameters(_ url: URL) -> [String: String] {
        var params: [String: String] = [:]
        func take(_ items: [URLQueryItem]?) {
            for item in items ?? [] where params[item.name] == nil {
                params[item.name] = item.value ?? ""
            }
        }
        take(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        if let fragment = url.fragment, fragment.contains("=") {
            var components = URLComponents()
            components.query = fragment
            take(components.queryItems)
        }
        return params
    }

    /// Safe to show. Host and path only — never the query or fragment values,
    /// which carry the exchange code and state.
    nonisolated static func callbackShape(_ url: URL) -> String {
        func clip(_ value: String) -> String {
            value.count <= 48 ? value : String(value.prefix(48))
        }
        let host = url.host.map(clip) ?? "-"
        let path = url.path.isEmpty ? "-" : clip(url.path)
        let query = url.query == nil ? "0" : "1"
        let fragment: String
        if let value = url.fragment {
            fragment = value.isEmpty ? "empty" : "1"
        } else {
            fragment = "0"
        }
        var flags: [String] = []
        if url.user != nil { flags.append("user") }
        if url.password != nil { flags.append("password") }
        if url.port != nil { flags.append("port") }
        let extra = flags.isEmpty ? "" : " " + flags.joined(separator: ",")
        return "\(url.scheme ?? "-") host=\(host) path=\(path) query=\(query) frag=\(fragment)\(extra)"
    }

    /// A callback that isn't for this login. The attempt stays open so the
    /// real return link, which can arrive through the other delivery path,
    /// is still accepted.
    private nonisolated static func keepsLoginPending(_ error: Error) -> Bool {
        guard let authError = error as? AuthError else { return false }
        switch authError {
        case .invalidCallback, .invalidState: return true
        default: return false
        }
    }

    // MARK: - Startup — rehydrate from Keychain

    /// Resilient to transient network failures: never drops an authenticated
    /// user to `.signedOut` on a `/session` hiccup when valid tokens are
    /// present. Refreshes proactively if the access token is near/past expiry.
    /// Concurrent callers (launch, a background intent) share one restore.
    public func restore() async {
        if let restoreInFlight {
            await restoreInFlight.value
            return
        }
        let task = Task { await self.performRestore() }
        restoreInFlight = task
        await task.value
        restoreInFlight = nil
    }

    private func performRestore() async {
        #if DEBUG
        if let fake = Self.devFakeState {
            state = fake
            return
        }
        #endif
        let stored: AuthTokens?
        do {
            stored = try store.readTokens()
        } catch .unavailable {
            authLog.info("restore: keychain locked until first unlock; waiting")
            restoreWhenUnlocked()
            return
        } catch {
            authLog.error("restore: keychain read failed")
            stored = nil
        }
        tokensLoaded = true
        tokens = stored
        guard let stored else {
            authLog.info("restore: no tokens → signedOut")
            state = .signedOut
            return
        }

        // Show the cached user at once so the UI doesn't wait on the network
        // work below.
        let cached = store.loadUser()
        if let cached {
            state = .signedIn(cached)
        } else if case .signedOut = state {
            state = .restoring
        }

        if stored.isExpired(buffer: 30) {
            guard stored.refreshToken != nil else {
                authLog.warning("restore: tokens expired and no refresh token")
                expireSession(user: cached)
                return
            }
            authLog.info("restore: tokens stale, refreshing before UI settles")
            await refresh()
            if cached == nil, case .restoring = state, let tokens {
                await loadSessionUser(token: tokens.accessToken)
            }
            settleRestoring()
            return
        }

        scheduleSilentRefresh(for: stored)
        let restoredGeneration = generation
        guard cached != nil else {
            // Nothing to show until the profile arrives.
            await upgradeUser(token: stored.accessToken, generation: restoredGeneration, hadCachedUser: false)
            settleRestoring()
            return
        }
        Task { [weak self] in
            await self?.upgradeUser(token: stored.accessToken, generation: restoredGeneration, hadCachedUser: true)
        }
    }

    /// Tokens but no user, and the network couldn't supply one: offer
    /// sign-in rather than a blank screen.
    private func settleRestoring() {
        if case .restoring = state { state = .signedOut }
    }

    /// Refreshes the cached profile from /api/auth/session. A failure keeps
    /// the cached user; without one, a token refresh is the last resort.
    private func upgradeUser(token: String, generation restoredGeneration: Int, hadCachedUser: Bool) async {
        do {
            let user = try await fetchSessionUser(token: token)
            guard restoredGeneration == generation, tokens != nil else { return }
            try? store.saveUser(user)
            switch state {
            case .signedIn, .signedOut, .restoring: state = .signedIn(user)
            case .signingIn, .sessionExpired: break
            }
        } catch {
            authLog.debug("restore: session fetch failed (staying with cached user)")
            guard restoredGeneration == generation, !hadCachedUser else { return }
            if case .refreshed(let fresh) = await refresh() {
                await loadSessionUser(token: fresh)
            }
        }
    }

    private func loadSessionUser(token: String) async {
        let current = generation
        guard let user = try? await fetchSessionUser(token: token), current == generation, tokens != nil else { return }
        try? store.saveUser(user)
        switch state {
        case .signedOut, .restoring: state = .signedIn(user)
        case .signedIn, .signingIn, .sessionExpired: break
        }
    }

    private func restoreWhenUnlocked() {
        guard unlockObserver == nil else { return }
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.unlockObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.unlockObserver = nil
                }
                Task { await self.restore() }
            }
        }
    }

    // MARK: - Login

    /// Opens OAuth in an ASWebAuthenticationSession and exchanges the returned
    /// one-time code for tokens via PKCE. A second call while one is open is
    /// ignored.
    ///
    /// - Parameter provider: Passed through as `provider`; the gateway
    ///   currently always shows AuthKit's own provider list.
    public func login(provider: String? = nil) async {
        guard pendingPKCE == nil, webAuthSession == nil else { return }
        if case .signingIn = state { return }
        guard let loginURL = prepareLogin(provider: provider) else {
            fail(.unknown("Could not build login URL"))
            return
        }

        do {
            let callbackURL = try await startWebAuth(url: loginURL, scheme: "collabute-mobile")
            try await handleCallback(url: callbackURL)
        } catch {
            // The same callback can also arrive through onOpenURL and win;
            // that path reports its own outcome. A link that isn't ours must
            // not clear the in-flight login before that delivery lands.
            if exchanging { return }
            if case .signedIn = state { return }
            if case .signedOut = state { return }
            if Self.keepsLoginPending(error) {
                try? await Task.sleep(for: .milliseconds(400))
                if exchanging { return }
                if case .signedIn = state { return }
                if case .signedOut = state { return }
            }
            pendingPKCE = nil
            if let err = error as? AuthError {
                fail(err)
            } else if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                fail(.cancelled)
            } else {
                fail(.unknown("web authentication failed"))
            }
        }
    }

    /// Generates fresh PKCE parameters and the gateway login URL.
    func prepareLogin(provider: String?) -> URL? {
        stateBeforeLogin = state
        lastError = nil
        let pkce = PKCE()
        let base = apiURL.appendingPathComponent("api/auth/mobile/login")
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
        ]
        if let provider {
            items.append(URLQueryItem(name: "provider", value: provider))
        }
        comps.queryItems = items
        guard let url = comps.url else { return nil }
        pendingPKCE = pkce
        state = .signingIn
        return url
    }

    // MARK: - Callback handling (can also be called from onOpenURL)

    /// Handles `collabute-mobile://auth/callback?exchange_code=…&state=…`.
    /// Verifies the state nonce before anything else, then POSTs
    /// `{exchange_code, code_verifier}` to the gateway; tokens only come
    /// back in the response body, never in a URL. A callback that is not for
    /// the login in progress changes nothing.
    public func handleCallback(url: URL) async throws {
        guard Self.isAuthCallbackURL(url) else {
            let shape = Self.callbackShape(url)
            authLog.error("callback rejected \(shape, privacy: .public)")
            throw AuthError.invalidCallback(detail: shape)
        }
        guard let pkce = pendingPKCE else {
            // No login in progress: a stale or forged link. Leave the session alone.
            throw AuthError.invalidState
        }

        let params = Self.callbackParameters(url)
        guard let callbackState = params["state"], callbackState == pkce.state else {
            // Not ours: keep waiting for the real callback.
            throw AuthError.invalidState
        }

        // One-shot from here: a replay of the same URL can't re-run this flow.
        pendingPKCE = nil
        exchanging = true
        defer { exchanging = false }
        webAuthSession?.cancel()

        if let error = params["error"] {
            authLog.warning("callback: gateway error \(error.prefix(40), privacy: .public)")
            throw AuthError.server(message: error)
        }
        guard let exchangeCode = params["exchange_code"], !exchangeCode.isEmpty else {
            throw AuthError.missingToken
        }

        let exchange = try await self.exchange(code: exchangeCode, verifier: pkce.verifier)
        let tokens = AuthTokens.issued(accessToken: exchange.token, refreshToken: exchange.refreshToken)

        var user = exchange.user
        if user == nil {
            user = try? await fetchSessionUser(token: tokens.accessToken)
        }
        guard let user else {
            authLog.error("callback: no user for the new session")
            throw AuthError.exchangeFailed(status: 502, message: "no user")
        }

        do {
            try store.saveTokens(tokens)
        } catch {
            authLog.error("callback: could not persist tokens")
            if case .keychain(let status)? = error as? AuthError { throw AuthError.keychain(status: status) }
            throw AuthError.unknown("keychain")
        }
        try? store.saveUser(user)
        generation += 1
        self.tokens = tokens
        tokensLoaded = true
        transientRefreshFailures = 0
        freshTokenRejections = 0
        lastError = nil
        authLog.info("callback: signed in")
        state = .signedIn(user)
        scheduleSilentRefresh(for: tokens)
    }

    private struct ExchangeResponse: Decodable {
        let token: String
        let refreshToken: String?
        let user: AuthUser?

        private enum CodingKeys: String, CodingKey { case token, refreshToken, user }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            token = try container.decode(String.self, forKey: .token)
            refreshToken = try? container.decodeIfPresent(String.self, forKey: .refreshToken)
            user = try? container.decodeIfPresent(AuthUser.self, forKey: .user)
        }
    }

    private func exchange(code: String, verifier: String) async throws -> ExchangeResponse {
        let url = apiURL.appendingPathComponent("api/auth/mobile/exchange")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        struct Body: Encodable {
            let exchange_code: String
            let code_verifier: String
        }
        req.httpBody = try JSONEncoder().encode(Body(exchange_code: code, code_verifier: verifier))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw AuthError.exchangeFailed(status: 0, message: APIError.from(transportError: error).diagnosticMessage)
        }
        guard let http = response as? HTTPURLResponse else {
            throw AuthError.exchangeFailed(status: 0, message: "Missing HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AuthError.exchangeFailed(status: http.statusCode, message: "HTTP \(http.statusCode)")
        }
        do {
            return try JSONDecoder().decode(ExchangeResponse.self, from: data)
        } catch {
            throw AuthError.missingToken
        }
    }

    private func fetchSessionUser(token: String) async throws -> AuthUser {
        let url = apiURL.appendingPathComponent("api/auth/session")
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw AuthError.unknown("Session fetch failed")
        }
        struct SessionResponse: Decodable {
            let user: AuthUser
        }
        return try JSONDecoder().decode(SessionResponse.self, from: data).user
    }

    /// Surface a callback error that came in outside a `login()` task —
    /// typically from `onOpenURL`. Only a sign-in in progress can fail; an
    /// invalid link never changes an existing session.
    public func markCallbackError(_ error: Error) {
        guard case .signingIn = state else { return }
        if let authError = error as? AuthError {
            if Self.keepsLoginPending(authError) { return }
            fail(authError)
        } else {
            fail(.unknown("callback failed"))
        }
    }

    // MARK: - Logout

    /// Drops the session everywhere this service holds it: memory, Keychain,
    /// scheduled and in-flight refreshes, and any open sign-in sheet.
    public func signOut() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        refreshInFlight = nil
        lastRefreshAt = nil
        transientRefreshFailures = 0
        freshTokenRejections = 0
        stateBeforeLogin = .signedOut
        webAuthSession?.cancel()
        webAuthSession = nil
        anchorProvider = nil
        pendingPKCE = nil
        tokens = nil
        tokensLoaded = true
        store.clear()
        lastError = nil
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
        loadTokensIfNeeded()
        return tokens?.accessToken
    }

    /// Expiry of the current access token, if known (used to sync token lifetime to Apple Watch).
    public func currentAccessTokenExpiry() -> Date? {
        loadTokensIfNeeded()
        return tokens?.expiresAt
    }

    /// The access token, refreshed first when it has expired. Use this as the
    /// token provider for API clients: after a suspension the first request
    /// goes out with a live token instead of collecting a 401.
    public func validAccessToken() async -> String? {
        loadTokensIfNeeded()
        guard let current = tokens else { return nil }
        if current.isExpired(buffer: 30), current.refreshToken != nil, case .signedIn = state {
            if case .refreshed(let fresh) = await refresh() { return fresh }
        }
        return tokens?.accessToken
    }

    /// The `APIClient` 401 hook. Concurrent 401s share one refresh; a token
    /// that was already replaced is answered with the replacement; a session
    /// that is signed out or expired is never refreshed.
    public func handleUnauthorized(rejectedToken: String?) async -> TokenRefreshOutcome {
        guard case .signedIn = state else { return .rejected }
        loadTokensIfNeeded()
        guard let current = tokens else { return .rejected }
        if let rejectedToken, current.accessToken != rejectedToken {
            return .refreshed(current.accessToken)
        }
        if let refreshInFlight { return await refreshInFlight.value }
        if let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < 10 {
            // A token minted seconds ago was rejected: refreshing again won't
            // help. Twice means the session is gone, so ask for sign-in.
            freshTokenRejections += 1
            if freshTokenRejections >= 2 {
                authLog.warning("unauthorized: fresh token rejected again → sessionExpired")
                expireSession(user: nil)
            }
            return .rejected
        }
        guard current.refreshToken != nil else {
            expireSession(user: nil)
            return .rejected
        }
        return await refresh()
    }

    /// Refreshes the access token first if it has expired. For work that
    /// starts without the UI, like the Action Button launching the app in the
    /// background: restore() has already shown the cached user by then, but
    /// the token may still be stale.
    public func ensureFreshToken() async {
        _ = await validAccessToken()
    }

    // MARK: - Private

    private func loadTokensIfNeeded() {
        guard !tokensLoaded else { return }
        do {
            tokens = try store.readTokens()
            tokensLoaded = true
        } catch {
            tokens = nil
        }
    }

    private func fail(_ error: AuthError) {
        lastError = error
        switch stateBeforeLogin {
        case .sessionExpired:
            // Its tokens are already gone; the user and their screens stay.
            state = stateBeforeLogin
        case .signedIn:
            state = tokens == nil ? .signedOut : stateBeforeLogin
        case .signedOut, .signingIn, .restoring:
            state = .signedOut
        }
    }

    /// The refresh token was rejected: the session is over. Its tokens are
    /// dropped so nothing keeps retrying them; the user stays for the
    /// "Session expired" prompt.
    private func expireSession(user: AuthUser?) {
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        tokensLoaded = true
        let known: AuthUser?
        switch state {
        case .signedIn(let current), .sessionExpired(let current): known = current
        case .signedOut, .signingIn, .restoring: known = user ?? store.loadUser()
        }
        store.clear()
        if let known { try? store.saveUser(known) }
        state = known.map { .sessionExpired($0) } ?? .signedOut
    }

    private func scheduleSilentRefresh(for tokens: AuthTokens) {
        refreshTask?.cancel()
        guard let expiresAt = tokens.expiresAt,
              tokens.refreshToken != nil else { return }
        scheduleRefresh(after: max(10, expiresAt.timeIntervalSinceNow - 60))
    }

    private func scheduleRefresh(after seconds: TimeInterval) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// One refresh at a time: the server rotates refresh tokens, so two
    /// concurrent refreshes would race.
    @discardableResult
    private func refresh() async -> TokenRefreshOutcome {
        if let refreshInFlight {
            return await refreshInFlight.value
        }
        let task = Task { await self.performRefresh() }
        refreshInFlight = task
        let outcome = await task.value
        if refreshInFlight == task { refreshInFlight = nil }
        return outcome
    }

    private struct RefreshResponse: Decodable {
        let token: String
        let refreshToken: String?
        let user: AuthUser?

        private enum CodingKeys: String, CodingKey { case token, refreshToken, user }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            token = try container.decode(String.self, forKey: .token)
            refreshToken = try? container.decodeIfPresent(String.self, forKey: .refreshToken)
            user = try? container.decodeIfPresent(AuthUser.self, forKey: .user)
        }
    }

    private func performRefresh() async -> TokenRefreshOutcome {
        let startedGeneration = generation
        loadTokensIfNeeded()
        guard let current = tokens, let refreshToken = current.refreshToken else {
            authLog.warning("refresh: no refresh token → sessionExpired")
            expireSession(user: nil)
            return .rejected
        }

        struct RefreshBody: Encodable { let refreshToken: String }
        var req = URLRequest(url: apiURL.appendingPathComponent("api/auth/token/refresh"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // The gateway uses the current token to carry capture trust across the rotation.
        req.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONEncoder().encode(RefreshBody(refreshToken: refreshToken))

        let data: Data
        let http: HTTPURLResponse
        do {
            let (responseData, response) = try await session.data(for: req)
            guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            data = responseData
            http = httpResponse
        } catch {
            guard startedGeneration == generation else { return .rejected }
            authLog.warning("refresh: transport error")
            scheduleRetryAfterTransientFailure()
            return .unavailable
        }

        // Signed out (or signed in again) while this was in flight: the result
        // belongs to a session that no longer exists.
        guard startedGeneration == generation else { return .rejected }

        if Self.isTransientRefreshFailure(status: http.statusCode) {
            // 429, 5xx, a bad gateway minute: stay signed in and try again.
            authLog.warning("refresh: transient \(http.statusCode, privacy: .public)")
            scheduleRetryAfterTransientFailure()
            return .unavailable
        }
        // Anything else that isn't a usable 2xx (401, 400 or 403 for a revoked
        // token, a body without a token) is the gateway's verdict.
        guard (200..<300).contains(http.statusCode),
              let refreshed = try? JSONDecoder().decode(RefreshResponse.self, from: data) else {
            authLog.warning("refresh: rejected (\(http.statusCode, privacy: .public)) → sessionExpired")
            expireSession(user: nil)
            return .rejected
        }

        let newTokens = AuthTokens.issued(
            accessToken: refreshed.token,
            refreshToken: refreshed.refreshToken ?? refreshToken
        )
        do {
            try store.saveTokens(newTokens)
        } catch {
            authLog.error("refresh: could not persist rotated tokens")
        }
        tokens = newTokens
        lastRefreshAt = Date()
        transientRefreshFailures = 0
        freshTokenRejections = 0
        if let user = refreshed.user {
            try? store.saveUser(user)
            switch state {
            case .signedIn, .sessionExpired, .restoring: state = .signedIn(user)
            case .signedOut, .signingIn: break
            }
        } else if case .sessionExpired(let user) = state {
            state = .signedIn(user)
        }
        authLog.info("refresh: success")
        scheduleSilentRefresh(for: newTokens)
        return .refreshed(newTokens.accessToken)
    }

    /// Server answers that say nothing about the token: try again later.
    nonisolated static func isTransientRefreshFailure(status: Int) -> Bool {
        status == 408 || status == 429 || (500..<600).contains(status)
    }

    /// 30 s, then twice as long each time. Past the cap the timer stops: the
    /// next request (`validAccessToken` or a 401) tries again on its own.
    private func scheduleRetryAfterTransientFailure() {
        transientRefreshFailures += 1
        guard transientRefreshFailures <= Self.maxScheduledRefreshRetries else {
            authLog.warning("refresh: \(self.transientRefreshFailures, privacy: .public) transient failures, stopping the timer")
            refreshTask?.cancel()
            refreshTask = nil
            return
        }
        scheduleRefresh(after: 30 * pow(2, Double(transientRefreshFailures - 1)))
    }

    private func startWebAuth(url: URL, scheme: String) async throws -> URL {
        guard let window = Self.presentationWindow() else {
            throw AuthError.unknown("No window to present sign-in")
        }
        let provider = AnchorProvider(window: window)
        anchorProvider = provider
        defer {
            webAuthSession = nil
            anchorProvider = nil
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(scheme)
            ) { callbackURL, error in
                if let error { continuation.resume(throwing: error); return }
                guard let callbackURL else {
                    continuation.resume(throwing: AuthError.invalidCallback(detail: "no-url")); return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = provider
            // Ephemeral so sign-out actually clears the WorkOS SSO cookie; also
            // prevents identity hints from leaking between accounts on shared devices.
            session.prefersEphemeralWebBrowserSession = true
            self.webAuthSession = session
            if !session.start() {
                continuation.resume(throwing: AuthError.unknown("Could not start web auth session"))
            }
        }
    }

    private static func presentationWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive }
        if let key = active?.keyWindow ?? active?.windows.first { return key }
        return scenes.lazy.compactMap { $0.keyWindow ?? $0.windows.first }.first
    }
}

/// Presents the sign-in sheet on a window resolved before the session starts,
/// so there is always an anchor to return.
private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow

    init(window: UIWindow) {
        self.window = window
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}
