import Foundation
import Testing
import UIKit
import Networking
@testable import Auth

@Suite struct PKCETests {
    @Test func rfc7636AppendixBVector() {
        #expect(PKCE.sha256Base64URL("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func verifierMeetsTheGatewayRules() {
        let pkce = PKCE()
        #expect(pkce.verifier.count == 43)
        #expect(pkce.verifier.range(of: "^[A-Za-z0-9_\\-.~]+$", options: .regularExpression) != nil)
        #expect(pkce.challenge == PKCE.sha256Base64URL(pkce.verifier))
        #expect(!pkce.challenge.contains("="))
    }

    @Test func everyLoginGetsFreshSecrets() {
        let a = PKCE(), b = PKCE()
        #expect(a.verifier != b.verifier)
        #expect(a.state != b.state)
    }
}

@Suite struct CallbackURLTests {
    @Test(arguments: [
        "collabute-mobile://auth/callback?exchange_code=abc&state=xyz",
        "COLLABUTE-MOBILE://auth/callback?error=access_denied",
        "collabute-mobile://auth/callback",
        "collabute-mobile://auth/callback?exchange_code=abc#",
        "collabute-mobile://auth/callback?exchange_code=abc&state=xyz#",
        "collabute-mobile:///auth/callback?exchange_code=abc&state=xyz",
        "collabute-mobile:auth/callback?exchange_code=abc&state=xyz",
        "collabute-mobile:/auth/callback?exchange_code=abc&state=xyz",
        "collabute-mobile://auth/callback/?exchange_code=abc",
        "collabute-mobile://auth/callback#exchange_code=abc&state=xyz",
    ])
    func accepts(_ raw: String) {
        #expect(AuthService.isAuthCallbackURL(URL(string: raw)!))
    }

    @Test(arguments: [
        "https://auth/callback?exchange_code=abc",
        "collabute://auth/callback?exchange_code=abc",
        "collabute-mobile://evil/callback",
        "collabute-mobile://auth/callback/extra",
        "collabute-mobile://auth/",
        "collabute-mobile://user:pw@auth/callback",
        "collabute-mobile://auth:8080/callback",
    ])
    func rejects(_ raw: String) {
        #expect(!AuthService.isAuthCallbackURL(URL(string: raw)!))
    }

    @Test func fragmentSuppliesParamsTheQueryOmitted() {
        let url = URL(string: "collabute-mobile://auth/callback#exchange_code=abc&state=xyz")!
        let params = AuthService.callbackParameters(url)
        #expect(params["exchange_code"] == "abc")
        #expect(params["state"] == "xyz")
    }

    @Test func queryWinsWhenTheFragmentRepeatsAKey() {
        let url = URL(string: "collabute-mobile://auth/callback?state=real#state=other&exchange_code=abc")!
        let params = AuthService.callbackParameters(url)
        #expect(params["state"] == "real")
        #expect(params["exchange_code"] == "abc")
    }

    @Test func rejectedShapeOmitsQueryValues() {
        let url = URL(string: "collabute-mobile://evil/callback?exchange_code=secret&state=hidden")!
        let shape = AuthService.callbackShape(url)
        #expect(shape.contains("host=evil"))
        #expect(shape.contains("path=/callback"))
        #expect(!shape.contains("secret"))
        #expect(!shape.contains("hidden"))
    }
}

@Suite struct TokenExpiryTests {
    @Test func expiryUsesTheTokenLifetimeNotTheDeviceClock() {
        let serverNow: TimeInterval = 1_800_000_000
        let token = jwt(iat: serverNow, exp: serverNow + 900)
        for skew in [-3600.0, 0, 600, 7200] {
            let received = Date(timeIntervalSince1970: serverNow + skew)
            let tokens = AuthTokens.issued(accessToken: token, refreshToken: "r", receivedAt: received)
            #expect(tokens.expiresIn == 900)
            #expect(!tokens.isExpired(buffer: 30, now: received.addingTimeInterval(800)))
            #expect(tokens.isExpired(buffer: 30, now: received.addingTimeInterval(880)))
        }
    }

    @Test func tokensWithoutClaimsAreTrustedForFifteenMinutesAtMost() {
        let received = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(AuthTokens.issued(accessToken: "opaque", refreshToken: nil, receivedAt: received).expiresIn == 900)
        let farExp = jwt(iat: nil, exp: received.timeIntervalSince1970 + 7 * 86400)
        #expect(AuthTokens.issued(accessToken: farExp, refreshToken: nil, receivedAt: received).expiresIn == 900)
        let pastExp = jwt(iat: nil, exp: received.timeIntervalSince1970 - 10)
        #expect(AuthTokens.issued(accessToken: pastExp, refreshToken: nil, receivedAt: received).isExpired(buffer: 0, now: received))
    }

    @Test func malformedTokensParseToNil() {
        #expect(AuthTokens.parseJwtExpiry("a.b") == nil)
        #expect(AuthTokens.parseJwtExpiry("a..c") == nil)
        #expect(AuthTokens.parseJwtExpiry("x.!!!.y") == nil)
        #expect(AuthTokens.parseJwtExpiry(jwt(iat: 1, exp: 2)) == Date(timeIntervalSince1970: 2))
    }

    @Test func tokensWithoutExpiryNeverReportExpired() {
        let tokens = AuthTokens(accessToken: "a", refreshToken: nil, expiresIn: 0, expiresAt: nil)
        #expect(!tokens.isExpired())
    }
}

@MainActor
@Suite struct AuthServiceTests {
    func signedIn(host: String, handler: @escaping StubURLProtocol.Handler) async -> (AuthService, MemoryTokenStore, String) {
        let access = freshToken("old")
        let store = MemoryTokenStore(tokens: .issued(accessToken: access, refreshToken: "refresh-1"), user: alice)
        StubURLProtocol.register(host: host, handler: handler)
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        await auth.restore()
        return (auth, store, access)
    }

    @Test func forgedCallbackWhileSignedInChangesNothing() async throws {
        let (auth, store, access) = await signedIn(host: uniqueHost()) { req in
            (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        #expect(auth.state == .signedIn(alice))
        await #expect(throws: AuthError.invalidState) {
            try await auth.handleCallback(url: URL(string: "collabute-mobile://auth/callback?error=access_denied&state=x")!)
        }
        auth.markCallbackError(AuthError.server(message: "access_denied"))
        #expect(auth.state == .signedIn(alice))
        #expect(auth.lastError == nil)
        #expect(store.storedTokens?.accessToken == access)
    }

    @Test func callbackWithWrongStateKeepsTheLoginPendingThenTheRealOneSignsIn() async throws {
        let host = uniqueHost()
        let exchanges = Recorder()
        let store = MemoryTokenStore()
        StubURLProtocol.register(host: host) { req in
            exchanges.record(req.url!.path)
            let body = try JSONSerialization.jsonObject(with: req.httpBody ?? Data()) as? [String: String]
            #expect(body?["exchange_code"] == "code-1")
            #expect(body?["code_verifier"]?.count == 43)
            return (200, Data(#"{"token":"\#(freshToken("new"))","refreshToken":"r1","user":\#(userJSON(alice)),"captureTrusted":true}"#.utf8))
        }
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        let loginURL = try #require(auth.prepareLogin(provider: nil))
        let state = try #require(URLComponents(url: loginURL, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
        #expect(loginURL.path == "/api/auth/mobile/login")
        #expect(auth.state == .signingIn)

        await #expect(throws: AuthError.invalidState) {
            try await auth.handleCallback(url: URL(string: "collabute-mobile://auth/callback?exchange_code=evil&state=forged")!)
        }
        #expect(auth.isAwaitingCallback)
        #expect(exchanges.all.isEmpty)

        try await auth.handleCallback(url: URL(string: "collabute-mobile://auth/callback?exchange_code=code-1&state=\(state)")!)
        #expect(auth.state == .signedIn(alice))
        #expect(store.storedTokens?.refreshToken == "r1")
        #expect(!auth.isAwaitingCallback)

        await #expect(throws: AuthError.invalidState) {
            try await auth.handleCallback(url: URL(string: "collabute-mobile://auth/callback?exchange_code=code-1&state=\(state)")!)
        }
        #expect(exchanges.all.count == 1)
    }

    @Test func exchangeWithoutAUserNeverSignsInAnUnknownAccount() async throws {
        let host = uniqueHost()
        let store = MemoryTokenStore()
        StubURLProtocol.register(host: host) { req in
            if req.url!.path.hasSuffix("/exchange") {
                return (200, Data(#"{"token":"\#(freshToken("n"))","refreshToken":"r1","user":{}}"#.utf8))
            }
            return (503, Data())
        }
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        let loginURL = try #require(auth.prepareLogin(provider: nil))
        let state = URLComponents(url: loginURL, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
        await #expect(throws: AuthError.self) {
            try await auth.handleCallback(url: URL(string: "collabute-mobile://auth/callback?exchange_code=c&state=\(state)")!)
        }
        #expect(store.storedTokens == nil)
        if case .signedIn = auth.state { Issue.record("must not sign in without a user") }
    }

    @Test func concurrentUnauthorizedRequestsShareOneRefresh() async {
        let refreshes = Recorder()
        let newToken = freshToken("new")
        let (auth, store, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                refreshes.record("refresh")
                #expect(req.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
                return (200, Data(#"{"token":"\#(newToken)","refreshToken":"refresh-2"}"#.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        let outcomes = await withTaskGroup(of: TokenRefreshOutcome.self) { group in
            for _ in 0..<6 { group.addTask { await auth.handleUnauthorized(rejectedToken: old) } }
            var all: [TokenRefreshOutcome] = []
            for await outcome in group { all.append(outcome) }
            return all
        }
        #expect(refreshes.count("refresh") == 1)
        #expect(outcomes.allSatisfy { $0 == .refreshed(newToken) })
        #expect(store.storedTokens?.refreshToken == "refresh-2")
        #expect(auth.currentAccessToken() == newToken)

        #expect(await auth.handleUnauthorized(rejectedToken: old) == .refreshed(newToken))
        #expect(await auth.handleUnauthorized(rejectedToken: newToken) == .rejected)
        #expect(refreshes.count("refresh") == 1)
    }

    @Test func rejectedRefreshExpiresTheSessionAndStopsRetrying() async {
        let refreshes = Recorder()
        let (auth, store, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                refreshes.record("refresh")
                return (401, Data(#"{"message":"Refresh token is invalid or expired"}"#.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        #expect(await auth.handleUnauthorized(rejectedToken: old) == .rejected)
        #expect(auth.state == .sessionExpired(alice))
        #expect(store.storedTokens == nil)
        #expect(auth.currentAccessToken() == nil)
        #expect(await auth.handleUnauthorized(rejectedToken: old) == .rejected)
        #expect(refreshes.count("refresh") == 1)
    }

    @Test func transientRefreshFailureKeepsTheSession() async {
        let (auth, store, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") { return (502, Data()) }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        #expect(await auth.handleUnauthorized(rejectedToken: old) == .unavailable)
        #expect(auth.state == .signedIn(alice))
        #expect(store.storedTokens?.accessToken == old)
    }

    @Test func signOutDuringARefreshDoesNotResurrectTheSession() async {
        let gate = DispatchSemaphore(value: 0)
        let arrived = Recorder()
        let (auth, store, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                arrived.record("refresh")
                gate.wait()
                return (200, Data(#"{"token":"\#(freshToken("late"))","refreshToken":"refresh-late","user":\#(userJSON(alice))}"#.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        let pending = Task { await auth.handleUnauthorized(rejectedToken: old) }
        #expect(await eventually { arrived.count("refresh") == 1 })
        auth.signOut()
        gate.signal()
        #expect(await pending.value == .rejected)
        #expect(auth.state == .signedOut)
        #expect(store.storedTokens == nil)
        #expect(store.storedUser == nil)
        #expect(auth.currentAccessToken() == nil)
    }

    @Test func keychainLockedAtLaunchRestoresOnUnlock() async {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8)) }
        let store = MemoryTokenStore(tokens: .issued(accessToken: freshToken("a"), refreshToken: "r"), user: alice, locked: true)
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        #expect(auth.state == .restoring)
        await auth.restore()
        #expect(auth.state == .restoring)
        store.unlock()
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        #expect(await eventually { auth.state == .signedIn(alice) })
    }

    @Test func expiredTokensRefreshBeforeTheFirstRequest() async {
        let host = uniqueHost()
        let newToken = freshToken("new")
        StubURLProtocol.register(host: host) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                return (200, Data(#"{"token":"\#(newToken)","refreshToken":"r2"}"#.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        let now = Date().timeIntervalSince1970
        let expired = AuthTokens.issued(accessToken: jwt(iat: now - 1000, exp: now - 100), refreshToken: "r1", receivedAt: Date(timeIntervalSinceNow: -1000))
        let store = MemoryTokenStore(tokens: expired, user: alice)
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        await auth.restore()
        #expect(auth.state == .signedIn(alice))
        #expect(await auth.validAccessToken() == newToken)
    }

    @Test func storedSessionIsSignedInBeforeRestoreRuns() {
        let store = MemoryTokenStore(tokens: .issued(accessToken: freshToken("a"), refreshToken: "r"), user: alice)
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(uniqueHost())")!, session: StubURLProtocol.session())
        #expect(auth.state == .signedIn(alice))
        #expect(auth.currentAccessToken() == store.storedTokens?.accessToken)
    }

    @Test func noStoredSessionStartsSignedOut() {
        let auth = AuthService(tokenStore: MemoryTokenStore(), apiURL: URL(string: "https://\(uniqueHost())")!, session: StubURLProtocol.session())
        #expect(auth.state == .signedOut)
    }

    @Test func tokensWithoutACachedUserRestoreThroughTheNetwork() async {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8)) }
        let store = MemoryTokenStore(tokens: .issued(accessToken: freshToken("a"), refreshToken: "r"))
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        #expect(auth.state == .restoring)
        await auth.restore()
        #expect(auth.state == .signedIn(alice))
    }

    @Test func restoringFallsBackToSignInWhenNoUserCanBeLoaded() async {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in (503, Data()) }
        let store = MemoryTokenStore(tokens: .issued(accessToken: freshToken("a"), refreshToken: "r"))
        let auth = AuthService(tokenStore: store, apiURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session())
        await auth.restore()
        #expect(auth.state == .signedOut)
    }

    @Test(arguments: [
        (400, #"{"message":"invalid_grant"}"#),
        (403, #"{"message":"revoked"}"#),
        (200, #"{"unexpected":true}"#),
        (200, "<html></html>"),
    ])
    func refreshVerdictsOtherThan401AlsoExpireTheSession(status: Int, body: String) async {
        let refreshes = Recorder()
        let (auth, store, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                refreshes.record("refresh")
                return (status, Data(body.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        #expect(await auth.handleUnauthorized(rejectedToken: old) == .rejected)
        #expect(auth.state == .sessionExpired(alice))
        #expect(store.storedTokens == nil)
        #expect(refreshes.count("refresh") == 1)
    }

    @Test func transientRefreshStatuses() {
        for status in [408, 429, 500, 502, 503, 504] {
            #expect(AuthService.isTransientRefreshFailure(status: status))
        }
        for status in [200, 400, 401, 403, 404] {
            #expect(!AuthService.isTransientRefreshFailure(status: status))
        }
    }

    @Test func aFreshTokenRejectedTwiceExpiresTheSession() async {
        let newToken = freshToken("new")
        let (auth, _, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") {
                return (200, Data(#"{"token":"\#(newToken)","refreshToken":"refresh-2"}"#.utf8))
            }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        #expect(await auth.handleUnauthorized(rejectedToken: old) == .refreshed(newToken))
        #expect(await auth.handleUnauthorized(rejectedToken: newToken) == .rejected)
        #expect(auth.state == .signedIn(alice))
        #expect(await auth.handleUnauthorized(rejectedToken: newToken) == .rejected)
        #expect(auth.state == .sessionExpired(alice))
        #expect(auth.currentAccessToken() == nil)
    }

    @Test func cancellingReauthenticationKeepsTheExpiredSession() async throws {
        let (auth, _, old) = await signedIn(host: uniqueHost()) { req in
            if req.url!.path.hasSuffix("/token/refresh") { return (401, Data()) }
            return (200, Data(#"{"user":\#(userJSON(alice))}"#.utf8))
        }
        _ = await auth.handleUnauthorized(rejectedToken: old)
        #expect(auth.state == .sessionExpired(alice))
        #expect(!auth.isReauthenticating)

        _ = try #require(auth.prepareLogin(provider: nil))
        #expect(auth.state == .signingIn)
        #expect(auth.isReauthenticating)

        auth.markCallbackError(AuthError.cancelled)
        #expect(auth.state == .sessionExpired(alice))
        #expect(auth.lastError == .cancelled)
    }

    @Test func aFirstSignInIsNotAReauthentication() throws {
        let auth = AuthService(tokenStore: MemoryTokenStore(), apiURL: URL(string: "https://\(uniqueHost())")!, session: StubURLProtocol.session())
        _ = try #require(auth.prepareLogin(provider: nil))
        #expect(auth.state == .signingIn)
        #expect(!auth.isReauthenticating)
    }
}
