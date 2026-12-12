import Foundation
import Testing
@testable import Networking

@Suite struct PathValidationTests {
    @Test(arguments: [
        "3f2c1a9e-2b7d-4a51-9c3e-8a1f0d6e7b42",
        "evt_20261114T090000Z",
        "040000008200E00074C5B7101A82E008@outlook.com",
        "AAMkAGI2T==",
        "job.v2:1",
        String(repeating: "a", count: 512),
    ])
    func accepts(_ id: String) throws {
        try validatePathId(id)
    }

    @Test(arguments: [
        "", ".", "..", "a/b", "a\\b", "a?b=1", "a#frag", "a%2Fb", "a b", "a\tb", "a\nb",
        "\u{202E}gnp.exe", "caf\u{00E9}", "a;b", "a&b", String(repeating: "a", count: 513),
    ])
    func rejects(_ id: String) {
        #expect(throws: APIError.self) { try validatePathId(id) }
    }
}

@Suite struct ErrorMappingTests {
    @Test func statusCodes() {
        #expect(APIClient.error(status: 200, data: Data(), retryAfterHeader: nil) == nil)
        #expect(APIClient.error(status: 204, data: Data(), retryAfterHeader: nil) == nil)
        #expect(APIClient.error(status: 401, data: Data(), retryAfterHeader: nil) == .unauthorized)
        #expect(APIClient.error(status: 403, data: Data(), retryAfterHeader: nil) == .forbidden)
        #expect(APIClient.error(status: 404, data: Data(), retryAfterHeader: nil) == .notFound)
    }

    @Test func rateLimitPrefersBodyThenHeader() {
        let body = Data(#"{"retryAfter":"12"}"#.utf8)
        #expect(APIClient.error(status: 429, data: body, retryAfterHeader: "30") == .rateLimited(retryAfter: 12))
        #expect(APIClient.error(status: 429, data: Data(), retryAfterHeader: " 30 ") == .rateLimited(retryAfter: 30))
        #expect(APIClient.error(status: 429, data: Data(), retryAfterHeader: "Wed, 21 Oct 2026 07:28:00 GMT") == .rateLimited(retryAfter: nil))
    }

    @Test func serverMessageNeverCarriesRawBody() {
        let html = Data("<html>secret stack trace</html>".utf8)
        #expect(APIClient.error(status: 502, data: html, retryAfterHeader: nil) == .server(status: 502, message: "HTTP 502"))
        let nest = Data(#"{"statusCode":400,"message":["title must be a string","id is required"],"error":"Bad Request"}"#.utf8)
        #expect(APIClient.error(status: 400, data: nest, retryAfterHeader: nil)
            == .server(status: 400, message: "title must be a string; id is required"))
        let long = Data(#"{"message":"\#(String(repeating: "x", count: 500))"}"#.utf8)
        if case .server(_, let message)? = APIClient.error(status: 500, data: long, retryAfterHeader: nil) {
            #expect(message.count == 200)
        } else {
            Issue.record("expected server error")
        }
    }

    @Test func transportErrors() {
        #expect(APIError.from(transportError: URLError(.cancelled)) == .cancelled)
        #expect(APIError.from(transportError: CancellationError()) == .cancelled)
        #expect(APIError.from(transportError: URLError(.notConnectedToInternet)) == .offline)
        #expect(APIError.from(transportError: URLError(.timedOut)).isTransient)
        #expect(APIError.from(transportError: URLError(.networkConnectionLost)).isTransient)
        #expect(!APIError.from(transportError: URLError(.serverCertificateUntrusted)).isTransient)
        #expect(!APIError.offline.isTransient)
        #expect(APIError.server(status: 503, message: "").isTransient)
        #expect(!APIError.server(status: 500, message: "").isTransient)
    }

    @Test func userMessages() {
        #expect(UserFacingError.message(for: URLError(.notConnectedToInternet)) == APIError.offline.userMessage)
        #expect(UserFacingError.message(for: CancellationError()) == APIError.cancelled.userMessage)
        struct Other: Error {}
        #expect(UserFacingError.message(for: Other(), fallback: "fallback") == "fallback")
        #expect(!APIError.server(status: 503, message: "db password wrong").userMessage.contains("password"))
    }
}

@Suite struct URLBuildingTests {
    let base = URL(string: "https://api.collabute.ai/")!

    @Test func keepsQueryAndNormalizesSlash() {
        #expect(APIClient.makeURL(base: base, path: "api/meetings?page=1&limit=100")?.absoluteString
            == "https://api.collabute.ai/api/meetings?page=1&limit=100")
        #expect(APIClient.makeURL(base: base, path: "/api/inbox")?.absoluteString == "https://api.collabute.ai/api/inbox")
    }

    @Test func refusesToLeaveTheGateway() {
        #expect(APIClient.makeURL(base: base, path: "//evil.example/x") == nil)
        #expect(APIClient.makeURL(base: URL(string: "https://api.collabute.ai")!, path: "@evil.example/x")?.host == "api.collabute.ai")
    }

    @Test func logPathDropsQueryAndFragment() {
        #expect(APIClient.redactedLogPath("/api/meetings/search?q=secret#x") == "/api/meetings/search")
        #expect(APIClient.redactedLogPath("?q=1") == "/")
    }

    @Test func environmentNeverCrashes() {
        let prod = CBEnvironment.productionURL
        #expect(CBEnvironment.resolve(nil, allowedSecureSchemes: ["https"], allowInsecure: false) == prod)
        #expect(CBEnvironment.resolve("not a url", allowedSecureSchemes: ["https"], allowInsecure: false) == prod)
        #expect(CBEnvironment.resolve("$(COLLABUTE_API_URL)", allowedSecureSchemes: ["https"], allowInsecure: false) == prod)
        #expect(CBEnvironment.resolve("http://localhost:8080", allowedSecureSchemes: ["https"], allowInsecure: false) == prod)
        #expect(CBEnvironment.resolve("http://localhost:8080", allowedSecureSchemes: ["https"], allowInsecure: true).host == "localhost")
        #expect(CBEnvironment.resolve("wss://api.collabute.ai", allowedSecureSchemes: ["https"], allowInsecure: false) == prod)
        #expect(CBEnvironment.resolve("wss://ws.collabute.ai", allowedSecureSchemes: ["https", "wss"], allowInsecure: false).host == "ws.collabute.ai")
        #expect(CBEnvironment.resolve(" https://api.collabute.ai ", allowedSecureSchemes: ["https"], allowInsecure: false).host == "api.collabute.ai")
    }
}

@Suite struct APIClientTests {
    struct Item: Decodable, Sendable, Equatable { let id: String }
    struct Empty: Codable, Sendable {}

    @Test func refreshesOnceOn401AndRetriesWithTheNewToken() async throws {
        let host = uniqueHost()
        let seen = Counter()
        StubURLProtocol.register(host: host) { req in
            let auth = req.value(forHTTPHeaderField: "Authorization") ?? "none"
            seen.record(auth)
            if auth == "Bearer fresh" { return (200, [:], Data(#"{"success":true,"data":{"id":"m1","extra":1}}"#.utf8)) }
            return (401, [:], Data())
        }
        let refreshes = Counter()
        let client = APIClient(
            baseURL: URL(string: "https://\(host)")!,
            session: StubURLProtocol.session(),
            tokenProvider: { "stale" },
            unauthorizedHandler: { rejected in
                refreshes.record(rejected ?? "nil")
                return .refreshed("fresh")
            }
        )
        let item: Item = try await client.get("/api/meetings/m1")
        #expect(item == Item(id: "m1"))
        #expect(seen.all == ["Bearer stale", "Bearer fresh"])
        #expect(refreshes.all == ["stale"])
    }

    @Test func doesNotLoopWhenTheRefreshedTokenIsAlsoRejected() async {
        let host = uniqueHost()
        let calls = Counter()
        StubURLProtocol.register(host: host) { _ in calls.record("x"); return (401, [:], Data()) }
        let refreshes = Counter()
        let client = APIClient(
            baseURL: URL(string: "https://\(host)")!,
            session: StubURLProtocol.session(),
            tokenProvider: { "a" },
            unauthorizedHandler: { _ in refreshes.record("r"); return .refreshed("b") }
        )
        await #expect(throws: APIError.unauthorized) { let _: Item = try await client.get("/x") }
        #expect(calls.count == 2)
        #expect(refreshes.count == 1)
    }

    @Test func rejectedAndUnavailableRefreshMapToDistinctErrors() async {
        for (outcome, expected) in [(TokenRefreshOutcome.rejected, APIError.unauthorized),
                                    (.unavailable, .transport("session refresh unavailable"))] {
            let host = uniqueHost()
            StubURLProtocol.register(host: host) { _ in (401, [:], Data()) }
            let client = APIClient(
                baseURL: URL(string: "https://\(host)")!,
                session: StubURLProtocol.session(),
                tokenProvider: { "a" },
                unauthorizedHandler: { _ in outcome }
            )
            await #expect(throws: expected) { let _: Item = try await client.get("/x") }
        }
    }

    @Test func retriesIdempotentRequestsOnTransientStatus() async throws {
        let host = uniqueHost()
        let calls = Counter()
        StubURLProtocol.register(host: host) { _ in
            calls.record("x")
            return calls.count < 2 ? (503, [:], Data()) : (200, [:], Data(#"{"id":"ok"}"#.utf8))
        }
        let client = APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { nil })
        let item: Item = try await client.get("/x")
        #expect(item.id == "ok")
        #expect(calls.count == 2)
    }

    @Test func neverRetriesPost() async {
        let host = uniqueHost()
        let calls = Counter()
        StubURLProtocol.register(host: host) { _ in calls.record("x"); return (503, [:], Data()) }
        let client = APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { nil })
        await #expect(throws: APIError.server(status: 503, message: "HTTP 503")) {
            let _: Empty = try await client.post("/x", body: Empty())
        }
        #expect(calls.count == 1)
    }

    @Test func offlineFailsFastWithoutRetry() async {
        let host = uniqueHost()
        let calls = Counter()
        StubURLProtocol.register(host: host) { _ in calls.record("x"); throw URLError(.notConnectedToInternet) }
        let client = APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { nil })
        await #expect(throws: APIError.offline) { let _: Item = try await client.get("/x") }
        #expect(calls.count == 1)
    }

    @Test func noContentDecodesAsEmpty() async throws {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { req in
            #expect(req.httpMethod == "DELETE")
            #expect(req.value(forHTTPHeaderField: "Content-Type") == nil)
            return (204, [:], Data())
        }
        let client = APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { nil })
        let _: Empty = try await client.delete("/api/inbox/abc")
    }

    @Test func decodingErrorNamesTheFieldNotTheValue() async {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in (200, [:], Data(#"{"name":"private meeting title"}"#.utf8)) }
        let client = APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { nil })
        do {
            let _: Item = try await client.get("/x")
            Issue.record("expected decoding error")
        } catch let APIError.decoding(summary) {
            #expect(summary.contains("id"))
            #expect(!summary.contains("private"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}

@Suite struct AuthorizedStreamTests {
    func open(host: String, handler: UnauthorizedHandler?) async throws -> HTTPURLResponse {
        let (_, http) = try await openAuthorizedStream(
            session: StubURLProtocol.session(),
            tokenProvider: { "stale" },
            unauthorizedHandler: handler
        ) { token in
            var request = URLRequest(url: URL(string: "https://\(host)/api/chat/stream")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return request
        }
        return http
    }

    @Test func a401RefreshesOnceAndReopensWithTheNewToken() async throws {
        let host = uniqueHost()
        let seen = Counter()
        StubURLProtocol.register(host: host) { req in
            let auth = req.value(forHTTPHeaderField: "Authorization") ?? "none"
            seen.record(auth)
            return auth == "Bearer fresh" ? (200, [:], Data("data: {}\n\n".utf8)) : (401, [:], Data())
        }
        let refreshes = Counter()
        let http = try await open(host: host) { rejected in
            refreshes.record(rejected ?? "nil")
            return .refreshed("fresh")
        }
        #expect(http.statusCode == 200)
        #expect(seen.all == ["Bearer stale", "Bearer fresh"])
        #expect(refreshes.all == ["stale"])
    }

    @Test func aSecond401IsReturnedInsteadOfLooping() async throws {
        let host = uniqueHost()
        let calls = Counter()
        StubURLProtocol.register(host: host) { _ in calls.record("x"); return (401, [:], Data()) }
        let http = try await open(host: host) { _ in .refreshed("b") }
        #expect(http.statusCode == 401)
        #expect(calls.count == 2)
    }

    @Test func refreshOutcomesMapLikeAPIClient() async {
        for (outcome, expected) in [(TokenRefreshOutcome.rejected, APIError.unauthorized),
                                    (.unavailable, .transport("session refresh unavailable"))] {
            let host = uniqueHost()
            StubURLProtocol.register(host: host) { _ in (401, [:], Data()) }
            await #expect(throws: expected) { _ = try await open(host: host) { _ in outcome } }
        }
    }

    @Test func withoutAHandlerThe401IsReturned() async throws {
        let host = uniqueHost()
        StubURLProtocol.register(host: host) { _ in (401, [:], Data()) }
        #expect(try await open(host: host, handler: nil).statusCode == 401)
    }
}

@Suite struct LocalSnapshotCacheTests {
    @Test func savesAndLoadsForTheSameOwnerOnly() async {
        let key = "test.\(UUID().uuidString)"
        LocalSnapshotCache.save(["a", "b"], key: key, owner: "u1")
        #expect(await LocalSnapshotCache.load([String].self, key: key, owner: "u1") == ["a", "b"])
        #expect(await LocalSnapshotCache.load([String].self, key: key, owner: "u2") == nil)
        #expect(await LocalSnapshotCache.load([String].self, key: key, owner: nil) == nil)
        LocalSnapshotCache.clear(keys: [key])
    }

    @Test func theLatestSaveWins() async {
        let key = "test.\(UUID().uuidString)"
        for n in 0..<20 { LocalSnapshotCache.save([n], key: key, owner: "u1") }
        #expect(await LocalSnapshotCache.load([Int].self, key: key, owner: "u1") == [19])
        LocalSnapshotCache.clear(keys: [key])
    }

    @Test func clearDeletesAndIsCounted() async {
        let key = "test.\(UUID().uuidString)"
        LocalSnapshotCache.save(["a"], key: key, owner: "u1")
        #expect(LocalSnapshotCache.clearCount(key: key) == 0)
        LocalSnapshotCache.clear(keys: [key])
        #expect(LocalSnapshotCache.clearCount(key: key) == 1)
        #expect(await LocalSnapshotCache.load([String].self, key: key, owner: "u1") == nil)
    }

    @Test func theOldUserDefaultsCopyIsDropped() async {
        let key = "test.\(UUID().uuidString)"
        let legacy = "com.collabute.mobile.snapshot-cache." + key
        UserDefaults.standard.set(Data("{}".utf8), forKey: legacy)
        #expect(await LocalSnapshotCache.load([String].self, key: key, owner: "u1") == nil)
        #expect(UserDefaults.standard.data(forKey: legacy) == nil)
    }
}
