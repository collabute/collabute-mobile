import Foundation
import Networking
import Testing
@testable import Routines

/// Answers requests from a per-test script instead of the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int
        var body: String
    }

    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> Reply)?
    nonisolated(unsafe) static var requests: [String] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requests.append("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
        let handler = Self.handler
        Self.lock.unlock()
        let reply = handler?(request) ?? Reply(status: 500, body: "{}")
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite(.serialized) struct RoutinesStoreTests {
    private func makeStore(_ handler: @escaping @Sendable (URLRequest) -> StubProtocol.Reply) -> RoutinesStore {
        StubProtocol.lock.lock()
        StubProtocol.handler = handler
        StubProtocol.requests = []
        StubProtocol.lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: URLSession(configuration: config)) { "token" }
        return RoutinesStore(client: client)
    }

    nonisolated private static func schedule(_ id: String, status: String = "active") -> String {
        #"{"id":"\#(id)","kind":"RECURRING","name":"Routine \#(id)","prompt":"p","status":"\#(status)","timezone":"UTC","scheduleSpec":{"type":"cron","expression":"0 8 * * 1-5"},"nextRunAt":null,"lastRunAt":null,"lastRun":null,"context":null}"#
    }

    nonisolated private static var list: String { #"{"schedules":[\#(schedule("s1")),\#(schedule("s2", status: "paused"))]}"# }

    @Test func loadsAndReportsFailureOnlyWhenEmpty() async {
        let store = makeStore { _ in .init(status: 200, body: Self.list) }
        await store.load()
        #expect(store.schedules.map(\.id) == ["s1", "s2"])
        #expect(store.loadError == nil)

        let failing = makeStore { _ in .init(status: 500, body: #"{"message":"boom"}"#) }
        await failing.load()
        #expect(failing.schedules.isEmpty)
        #expect(failing.loadError != nil)
    }

    @Test func deleteTreats204AsSuccess() async {
        let store = makeStore { request in
            request.httpMethod == "DELETE" ? .init(status: 204, body: "") : .init(status: 200, body: Self.list)
        }
        await store.load()
        await store.delete(store.schedules[0])
        #expect(store.schedules.map(\.id) == ["s2"])
        #expect(store.message == nil)
    }

    @Test func failedDeletePutsTheRoutineBackWhereItWas() async {
        let store = makeStore { request in
            request.httpMethod == "DELETE" ? .init(status: 500, body: "{}") : .init(status: 200, body: Self.list)
        }
        await store.load()
        await store.delete(store.schedules[0])
        #expect(store.schedules.map(\.id) == ["s1", "s2"])
        #expect(store.message != nil)
    }

    @Test func failedPauseRollsBackEvenIfTheListChanged() async {
        let store = makeStore { request in
            request.httpMethod == "PATCH" ? .init(status: 500, body: "{}") : .init(status: 200, body: Self.list)
        }
        await store.load()
        await store.setPaused(store.schedules[0], paused: true)
        #expect(store.schedules.first { $0.id == "s1" }?.status == "active")
        #expect(store.message != nil)
    }

    @Test func pauseKeepsTheServersVersion() async {
        let store = makeStore { request in
            request.httpMethod == "PATCH" ? .init(status: 200, body: Self.schedule("s1", status: "paused")) : .init(status: 200, body: Self.list)
        }
        await store.load()
        await store.setPaused(store.schedules[0], paused: true)
        #expect(store.schedules.first { $0.id == "s1" }?.isPaused == true)
    }

    @Test func pausedRoutinesCannotRunNow() async {
        let store = makeStore { _ in .init(status: 200, body: Self.list) }
        await store.load()
        let paused = store.schedules[1]
        #expect(!store.canRunNow(paused))
        await store.runNow(paused)
        #expect(!StubProtocol.requests.contains { $0.hasSuffix("/run") })
        #expect(store.canRunNow(store.schedules[0]))
    }

    @Test func addingTheSameTemplateTwiceSendsOneRequest() async {
        let template = RoutineTemplate.all[0]
        let created = #"{"id":"new","kind":"RECURRING","name":"\#(template.name)","prompt":"p","status":"active","timezone":"UTC","scheduleSpec":{"type":"cron","expression":"0 8 * * 1-5"},"nextRunAt":null,"lastRunAt":null,"lastRun":null,"context":{"routineId":"\#(template.id)"}}"#
        let store = makeStore { request in
            request.httpMethod == "POST" ? .init(status: 201, body: created) : .init(status: 200, body: #"{"schedules":[]}"#)
        }
        async let first: Void = store.add(template)
        async let second: Void = store.add(template)
        _ = await (first, second)
        #expect(StubProtocol.requests.filter { $0 == "POST /api/schedules" }.count == 1)
        #expect(store.isAdded(template))
    }

    @Test func rejectsUnsafeIdsBeforeTouchingTheNetwork() async {
        let store = makeStore { _ in .init(status: 200, body: #"{"schedules":[\#(Self.schedule("../admin"))]}"#) }
        await store.load()
        await store.delete(store.schedules[0])
        #expect(!StubProtocol.requests.contains { $0.hasPrefix("DELETE") })
    }
}
