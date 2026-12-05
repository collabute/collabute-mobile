import Foundation
import SocketIO
import Starscream
import Observation
import OSLog
import Networking

private let realtimeLog = Logger(subsystem: "com.collabute.mobile", category: "Realtime")

/// Long-lived Socket.IO connection for user-scoped realtime events.
///
/// Separate from `AudioStreamClient` because the audio client only lives for
/// the duration of one recording — this one runs while the user is signed in
/// and the app is in the foreground. Connects to `${CBEnvironment.wsURL}/ws`
/// over WebSocket only. The gateway authenticates the upgrade from the
/// `Authorization` header (websocket-proxy.service.ts); the handshake
/// `auth.token` is for a direct meeting-service connection.
///
/// Reconnects itself with exponential backoff and jitter, asking the token
/// provider for a token on every attempt, and delivers events to every
/// `events()` subscriber across disconnects.
@MainActor
@Observable
public final class RealtimeEventsClient {

    public enum ConnectionState: Equatable, Sendable {
        case disconnected, connecting, connected
        case reconnecting(attempt: Int)
        case failed(String)
    }

    public private(set) var state: ConnectionState = .disconnected

    /// Attempts before giving up until the next `connect()` (the app calls it
    /// on every return to the foreground). About five minutes with the cap.
    public static let maxReconnectAttempts = 12

    private let wsBaseURL: URL
    private let tokenProvider: @Sendable () async -> String?

    @ObservationIgnored private var manager: SocketManager?
    @ObservationIgnored private var socket: SocketIOClient?
    @ObservationIgnored private var subscribers: [UUID: AsyncStream<RealtimeEvent>.Continuation] = [:]
    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    /// Identifies the live socket; callbacks from a torn-down one are ignored.
    @ObservationIgnored private var connectionID = 0

    public init(
        wsBaseURL: URL = CBEnvironment.wsURL,
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.wsBaseURL = wsBaseURL
        self.tokenProvider = tokenProvider
    }

    // MARK: - Public API

    /// A stream of decoded events. Every caller gets its own stream; streams
    /// stay open across disconnects and reconnects.
    public func events() -> AsyncStream<RealtimeEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream(bufferingPolicy: .bufferingNewest(200))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers[id] = nil }
        }
        return stream
    }

    /// Connects now, or cuts a scheduled reconnect short. A no-op while a
    /// socket is open or opening.
    public func connect() async {
        wantsConnection = true
        guard manager == nil, !opening else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        attempt = 0
        await openSocket()
    }

    /// Closes the socket and stops reconnecting. Subscribers stay attached.
    public func disconnect() {
        wantsConnection = false
        reconnectTask?.cancel()
        reconnectTask = nil
        attempt = 0
        teardown()
        state = .disconnected
    }

    /// Backoff before reconnect attempt `attempt` (1-based): 1s doubling to a
    /// 30s cap, each drawn from the upper half so clients spread out.
    nonisolated static func reconnectDelay(attempt: Int, random: Double = .random(in: 0...1)) -> Duration {
        let ceiling = min(30, pow(2, Double(max(0, attempt - 1))))
        let seconds = ceiling / 2 + ceiling / 2 * min(max(random, 0), 1)
        return .milliseconds(Int(seconds * 1000))
    }

    // MARK: - Connection

    /// Bearer on the upgrade, and no built-in reconnects (this client
    /// reconnects itself). `FoundationSecurity` runs the system trust
    /// evaluation. Starscream's engine accepts any certificate when no
    /// pinner is set. URLSession (`useCustomEngine(false)`) is not used:
    /// socket.io 16.1.1 ignores that engine's connection errors, so a
    /// failed socket never reconnects.
    nonisolated static func socketConfig(token: String) -> SocketIOClientConfiguration {
        [
            .forceWebsockets(true),
            .reconnects(false),
            .extraHeaders(["Authorization": "Bearer \(token)"]),
            .handleQueue(.main),
            .compress,
            .log(false),
            .security(FoundationSecurity()),
        ]
    }

    private func openSocket() async {
        opening = true
        defer { opening = false }
        state = attempt == 0 ? .connecting : .reconnecting(attempt: attempt)

        guard let token = await tokenProvider() else {
            realtimeLog.info("connect skipped: no session")
            state = .failed("Not authenticated")
            return
        }
        guard wantsConnection, manager == nil else { return }

        connectionID &+= 1
        let id = connectionID
        let manager = SocketManager(socketURL: wsBaseURL, config: Self.socketConfig(token: token))
        let socket = manager.socket(forNamespace: "/ws")
        self.manager = manager
        self.socket = socket
        installHandlers(socket, id: id)
        socket.connect(withPayload: ["token": token], timeoutAfter: 20) { [weak self] in
            MainActor.assumeIsolated { self?.connectionLost(id, reason: "connect timeout") }
        }
    }

    private func teardown() {
        connectionID &+= 1
        socket?.removeAllHandlers()
        socket?.disconnect()
        manager?.disconnect()
        socket = nil
        manager = nil
    }

    private func connectionLost(_ id: Int, reason: String) {
        guard id == connectionID else { return }
        realtimeLog.info("socket lost: \(reason, privacy: .public)")
        teardown()
        guard wantsConnection else {
            state = .disconnected
            return
        }
        attempt += 1
        guard attempt <= Self.maxReconnectAttempts else {
            state = .failed("Couldn't reach Collabute")
            return
        }
        state = .reconnecting(attempt: attempt)
        let delay = Self.reconnectDelay(attempt: attempt)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.openSocket()
        }
    }

    // MARK: - Handlers

    private func installHandlers(_ socket: SocketIOClient, id: Int) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, id == self.connectionID else { return }
                self.attempt = 0
                self.state = .connected
            }
        }
        socket.on(clientEvent: .disconnect) { [weak self] data, _ in
            let reason = (data.first as? String) ?? "disconnect"
            MainActor.assumeIsolated { self?.connectionLost(id, reason: reason) }
        }
        socket.on(clientEvent: .error) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.connectionLost(id, reason: "error") }
        }
        for name in RealtimeEventDecoder.subscribedEvents {
            socket.on(name) { [weak self] data, _ in
                guard let event = RealtimeEventDecoder.decode(event: name, payload: data.first) else {
                    realtimeLog.debug("dropped malformed \(name, privacy: .public) payload")
                    return
                }
                MainActor.assumeIsolated {
                    guard let self, id == self.connectionID else { return }
                    for continuation in self.subscribers.values { continuation.yield(event) }
                }
            }
        }
    }
}
