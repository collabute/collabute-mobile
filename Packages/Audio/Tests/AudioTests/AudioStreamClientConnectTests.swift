import Foundation
import Network
import SocketIO
import Starscream
import Testing
@testable import Audio

struct AudioStreamClientConnectTests {
    @Test func configCarriesTheBearerHeaderWithNoBuiltInReconnects() {
        var headers: [String: String]?
        var reconnects: Bool?
        var websocketsOnly = false
        for option in AudioStreamClient.socketConfig(token: "abc") {
            switch option {
            case .extraHeaders(let value): headers = value
            case .reconnects(let value): reconnects = value
            case .forceWebsockets(let value): websocketsOnly = value
            default: break
            }
        }
        #expect(headers == ["Authorization": "Bearer abc"])
        #expect(reconnects == false)
        #expect(websocketsOnly)
    }

    @Test func configEvaluatesServerTrust() {
        var customEngine: Bool?
        var systemTrust = false
        for option in AudioStreamClient.socketConfig(token: "abc") {
            switch option {
            case .useCustomEngine(let enabled): customEngine = enabled
            case .security(let pinner): systemTrust = pinner is FoundationSecurity
            default: break
            }
        }
        // A nil pinner accepts any certificate. URLSession ignores this pinner
        // and drops connection errors, so the custom engine has to stay on.
        #expect(customEngine != false)
        #expect(systemTrust)
    }

    @Test func reconnectWaitGrowsToFiveSeconds() {
        let delays = (1...6).map { AudioStreamClient.reconnectDelay(attempt: $0) }
        #expect(delays == [.seconds(1), .seconds(2), .seconds(4), .seconds(5), .seconds(5), .seconds(5)])
    }

    @MainActor
    @Test func everyAttemptSendsAFreshTokenInTheUpgradeHeader() async throws {
        let server = try UpgradeRecorder()
        let port = try await server.start()
        defer { server.stop() }
        let tokens = TokenSource()
        let client = AudioStreamClient(
            wsBaseURL: URL(string: "http://127.0.0.1:\(port)")!,
            tokenProvider: { await tokens.next() },
            meetingId: "m"
        )
        await client.connect()
        for _ in 0..<60 where server.requests.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        await client.finishAndDisconnect(handOver: false)
        let requests = server.requests
        try #require(requests.count >= 2)
        #expect(requests[0].contains("Authorization: Bearer token-1"))
        #expect(requests[1].contains("Authorization: Bearer token-2"))
        for request in requests {
            let requestLine = request.prefix { $0 != "\r\n" }
            #expect(requestLine.contains("transport=websocket"))
            #expect(!requestLine.contains("token"))
        }
    }
}

private actor TokenSource {
    private var count = 0
    func next() -> String {
        count += 1
        return "token-\(count)"
    }
}

/// Accepts TCP connections, records the first bytes (the HTTP upgrade) and
/// hangs up, so the client sees a failed connect.
private final class UpgradeRecorder: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var received: [String] = []

    var requests: [String] { lock.withLock { received } }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                if let data, let text = String(data: data, encoding: .utf8) { self.record(text) }
                connection.cancel()
            }
        }
    }

    func start() async throws -> UInt16 {
        listener.start(queue: .global())
        for _ in 0..<50 {
            if let port = listener.port?.rawValue, port != 0 { return port }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw CancellationError()
    }

    func stop() { listener.cancel() }

    private func record(_ request: String) {
        lock.withLock { received.append(request) }
    }
}
