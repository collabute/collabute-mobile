import Foundation
import SocketIO
import Starscream
import Observation
import OSLog

private let audioWsLog = Logger(subsystem: "com.collabute.mobile", category: "AudioStream")

/// Socket.IO client for one recording, matching desktop's `AudioStreamClient`
/// (release 2027.19) with acknowledged delivery:
///
/// - Connects to `${COLLABUTE_WS_URL}/ws` (websocket only) with `auth.token`,
///   fetching a fresh token for every connection.
/// - Joins with `meeting:join { meetingId, capabilities: ["transcript-interim"], appVersion }`
///   and sends audio only once the join is acknowledged.
/// - Every `audio:chunk` is sent with an ack and kept until the server takes
///   it; a drop puts unacknowledged chunks back in line, so a reconnect
///   resends them in order. About three minutes of audio is held while the
///   link is down; past that the oldest is dropped and counted.
/// - Reconnects for as long as the recording runs once it has connected;
///   gives up only if it never connects, or the server keeps refusing the
///   login (desktop's rules).
/// - A stop hands the backlog over (bounded wait for the link, acks) before
///   `audio:end`.
@MainActor
@Observable
public final class AudioStreamClient {

    public enum ConnectionState: Equatable, Sendable {
        case disconnected, connecting, connected, reconnecting(attempt: Int), failed(String)
    }

    /// How a stop's backlog handover went.
    public struct Handover: Sendable, Equatable {
        public let undeliveredChunks: Int
        public let undeliveredSeconds: Double
        /// The server acknowledged `audio:end`.
        public let ended: Bool
    }

    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var latestTranscript: LiveTranscriptSegment?
    public private(set) var transcriptHistory: [LiveTranscriptSegment] = []
    /// Seconds of audio captured but not yet acknowledged by the server.
    public private(set) var heldSeconds: Double = 0
    /// Seconds of audio that will never reach the server (buffer overflow
    /// while offline, or refused).
    public private(set) var lostSeconds: Double = 0
    /// True once the client stopped trying to reach the server for good.
    public private(set) var isGivenUp = false

    /// Desktop: 720 chunks for two sources, about 3 minutes.
    static let offlineBufferChunks = 360
    static let maxAttemptsBeforeFirstConnect = 5
    static let maxAuthRejections = 5
    static let connectTimeoutSeconds: Double = 10
    static let ackTimeoutSeconds: Double = 15
    /// A stop waits at most this long for a dropped link to come back…
    static let handoverReconnectWait: Duration = .seconds(6)
    /// …inside this cap for the whole handover. With the 10 s end call this
    /// stays well inside the background time iOS gives a finishing app.
    static let handoverCap: Duration = .seconds(8)

    private let wsBaseURL: URL
    private let tokenProvider: @Sendable () async -> String?
    private let meetingId: String
    private let diarize: Bool
    private let appVersion: String?

    private var manager: SocketManager?
    private var socket: SocketIOClient?
    /// Bumped for every new socket, so callbacks from an old one are ignored.
    private var generation = 0
    private var joined = false
    private var hasConnected = false
    private var reconnectAttempts = 0
    private var authRejections = 0
    private var joinRetries = 0
    private var finishing = false
    private var handingOver = false

    private var queue = ChunkDeliveryQueue(capacity: offlineBufferChunks)
    private let batchSize = 5
    private let batchInterval: Duration = .milliseconds(50)
    private let maxInFlight = 40
    private var flushTask: Task<Void, Never>?
    private var reportedLostChunks = 0

    private var transcriptContinuation: AsyncStream<LiveTranscriptSegment>.Continuation?
    private var namesContinuation: AsyncStream<LiveSpeakerNames>.Continuation?

    public init(
        wsBaseURL: URL,
        tokenProvider: @escaping @Sendable () async -> String?,
        meetingId: String,
        diarize: Bool = true,
        appVersion: String? = nil
    ) {
        self.wsBaseURL = wsBaseURL
        self.tokenProvider = tokenProvider
        self.meetingId = meetingId
        self.diarize = diarize
        self.appVersion = appVersion.map { String($0.prefix(64)) }
    }

    public convenience init(wsBaseURL: URL, token: String, meetingId: String, diarize: Bool = true) {
        self.init(wsBaseURL: wsBaseURL, tokenProvider: { token }, meetingId: meetingId, diarize: diarize)
    }

    // MARK: - Public API

    public func transcripts() -> AsyncStream<LiveTranscriptSegment> {
        let (stream, continuation) = AsyncStream.makeStream(of: LiveTranscriptSegment.self, bufferingPolicy: .bufferingNewest(256))
        transcriptContinuation?.finish()
        transcriptContinuation = continuation
        return stream
    }

    public func speakerNames() -> AsyncStream<LiveSpeakerNames> {
        let (stream, continuation) = AsyncStream.makeStream(of: LiveSpeakerNames.self, bufferingPolicy: .bufferingNewest(4))
        namesContinuation?.finish()
        namesContinuation = continuation
        return stream
    }

    public func connect() async {
        guard socket == nil, !finishing else { return }
        connectionState = .connecting
        await openSocket()
    }

    /// Queues a chunk; it goes out once the meeting is joined.
    public func sendChunk(_ payload: AudioChunkPayload) {
        guard !finishing else { return }
        queue.enqueue(payload)
        publishQueueState()
        scheduleFlush()
    }

    /// Called once if the client gives up for good (desktop's "Not saving").
    public var onGiveUp: (@MainActor (String) -> Void)?

    /// Hands the backlog over (unless `handOver` is false, for a discard),
    /// ends the audio stream and leaves.
    @discardableResult
    public func finishAndDisconnect(handOver: Bool = true) async -> Handover {
        finishing = true
        flushTask?.cancel()
        flushTask = nil
        if handOver { await handOverBacklog() }
        let left = queue.removeAll()
        let undeliveredSeconds = left.reduce(0) { $0 + $1.duration } + queue.lostSeconds
        if !left.isEmpty || queue.lostChunks > 0 {
            audioWsLog.error("stop: \(left.count) chunks never delivered, \(self.queue.lostChunks) lost earlier")
        }
        let ended = await endStream()
        tearDown()
        connectionState = .disconnected
        heldSeconds = 0
        transcriptContinuation?.finish()
        namesContinuation?.finish()
        return Handover(undeliveredChunks: left.count + queue.lostChunks, undeliveredSeconds: undeliveredSeconds, ended: ended)
    }

    // MARK: - Connection

    /// The gateway accepts the upgrade only with a Bearer header; the token
    /// is fixed per manager, so every attempt builds a new one (no built-in
    /// reconnects). `FoundationSecurity` runs the system trust evaluation.
    /// Starscream's engine accepts any certificate when no pinner is set.
    /// URLSession (`useCustomEngine(false)`) is not used: socket.io 16.1.1
    /// ignores that engine's connection errors, so a failed socket never
    /// reconnects.
    nonisolated static func socketConfig(token: String) -> SocketIOClientConfiguration {
        [
            .forceWebsockets(true),
            .reconnects(false),
            .extraHeaders(["Authorization": "Bearer \(token)"]),
            .compress,
            .log(false),
            .security(FoundationSecurity()),
        ]
    }

    /// 1, 2, 4, then 5 s between attempts.
    nonisolated static func reconnectDelay(attempt: Int) -> Duration {
        .seconds(min(5, 1 << min(max(attempt - 1, 0), 3)))
    }

    private func openSocket() async {
        let token = await tokenProvider()
        guard !finishing || handingOver, socket == nil else { return }
        guard let token, !token.isEmpty else {
            giveUp("Not signed in")
            return
        }
        generation += 1
        joined = false
        joinRetries = 0
        let manager = SocketManager(socketURL: wsBaseURL, config: Self.socketConfig(token: token))
        let socket = manager.socket(forNamespace: "/ws")
        self.manager = manager
        self.socket = socket
        installHandlers(socket, generation: generation)
        audioWsLog.info("connecting meeting=\(self.meetingId, privacy: .public)")
        // The gateway checks the header; the meeting service then reads
        // handshake.auth.token. Websocket-only, so it never travels in a URL.
        let attempt = generation
        socket.connect(withPayload: ["token": token], timeoutAfter: Self.connectTimeoutSeconds) { [weak self] in
            Task { @MainActor in self?.connectionLost(attempt, reason: "connect timeout") }
        }
    }

    private func tearDown() {
        generation += 1
        socket?.removeAllHandlers()
        socket?.disconnect()
        manager?.disconnect()
        socket = nil
        manager = nil
        joined = false
    }

    /// The server refused the login on this socket: start over with a fresh token.
    private func reauthenticate() {
        authRejections += 1
        guard authRejections < Self.maxAuthRejections else {
            giveUp("The server didn't accept the sign-in")
            return
        }
        audioWsLog.warning("socket not authenticated; reconnecting with a fresh token (\(self.authRejections))")
        queue.requeueInFlight()
        tearDown()
        connectionState = .reconnecting(attempt: authRejections)
        Task { await openSocket() }
    }

    private func giveUp(_ reason: String) {
        guard !isGivenUp else { return }
        audioWsLog.error("giving up on the audio stream: \(reason, privacy: .public)")
        isGivenUp = true
        queue.requeueInFlight()
        tearDown()
        connectionState = .failed(reason)
        onGiveUp?(reason)
    }

    private func installHandlers(_ socket: SocketIOClient, generation: Int) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            Task { @MainActor in self?.onConnect(generation) }
        }
        socket.on(clientEvent: .disconnect) { [weak self] data, _ in
            let reason = (data.first as? String) ?? "unknown"
            Task { @MainActor in self?.connectionLost(generation, reason: reason) }
        }
        socket.on(clientEvent: .error) { [weak self] data, _ in
            let message = (data.first as? String) ?? "Socket error"
            Task { @MainActor in self?.onSocketError(generation, message: message) }
        }
        socket.on(WSEvents.Server.transcriptRealtime) { [weak self] data, _ in
            guard let payload = data.first as? [String: Any], let segment = Self.decodeTranscript(payload) else {
                audioWsLog.warning("transcript:realtime payload not understood")
                return
            }
            Task { @MainActor in self?.emitTranscript(segment, generation) }
        }
        socket.on(WSEvents.Server.speakerNames) { [weak self] data, _ in
            guard let event = Self.decodeSpeakerNames(data.first) else { return }
            Task { @MainActor in self?.emitSpeakerNames(event, generation) }
        }
        socket.on(WSEvents.Server.error) { data, _ in
            let message = (data.first as? [String: Any])?["message"] as? String ?? "Backend error"
            audioWsLog.error("server error event: \(message, privacy: .public)")
        }
    }

    private func onConnect(_ generation: Int) {
        guard generation == self.generation, !isGivenUp else { return }
        hasConnected = true
        reconnectAttempts = 0
        connectionState = .connected
        join(generation)
    }

    private func join(_ generation: Int) {
        guard generation == self.generation, let socket else { return }
        var payload: [String: Any] = [
            "meetingId": meetingId,
            "capabilities": [WSEvents.transcriptInterimCapability],
            "diarize": diarize,
        ]
        if let appVersion { payload["appVersion"] = appVersion }
        socket.emitWithAck(WSEvents.Client.meetingJoin, payload).timingOut(after: 10) { [weak self] data in
            let ack = ChunkAck.classify(data)
            Task { @MainActor in self?.onJoinAck(ack, generation) }
        }
    }

    private func onJoinAck(_ ack: ChunkAck, _ generation: Int) {
        guard generation == self.generation else { return }
        switch ack {
        case .accepted, .noAck:
            // No answer still lets audio go: the server joins a socket to its
            // meeting on the first chunk.
            joined = true
            authRejections = 0
            audioWsLog.info("meeting joined; \(self.queue.count) chunks waiting")
            scheduleFlush()
        case .unauthenticated:
            // The server checks the token right after connecting, so a join
            // can beat it: try again briefly before calling the token bad.
            joinRetries += 1
            if joinRetries <= 3 {
                let delay = 400 * joinRetries
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(delay))
                    self?.join(generation)
                }
            } else {
                reauthenticate()
            }
        case .rejected(let message):
            giveUp(message)
        }
    }

    /// The socket dropped or never opened: start over on a new socket with a
    /// fresh token after a short wait.
    private func connectionLost(_ generation: Int, reason: String) {
        guard generation == self.generation else { return }
        joined = false
        queue.requeueInFlight()
        publishQueueState()
        audioWsLog.info("socket lost: \(reason, privacy: .public)")
        tearDown()
        guard !isGivenUp, !finishing || handingOver else { return }
        reconnectAttempts += 1
        if !hasConnected, reconnectAttempts > Self.maxAttemptsBeforeFirstConnect {
            giveUp("Couldn't reach Collabute")
            return
        }
        connectionState = .reconnecting(attempt: reconnectAttempts)
        let next = self.generation
        let delay = Self.reconnectDelay(attempt: reconnectAttempts)
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.generation == next else { return }
            await self.openSocket()
        }
    }

    private func onSocketError(_ generation: Int, message: String) {
        guard generation == self.generation else { return }
        audioWsLog.error("socket error: \(message, privacy: .public)")
        if socket?.status != .connected { connectionLost(generation, reason: "error") }
    }

    // MARK: - Delivery

    private func scheduleFlush() {
        guard flushTask == nil, !finishing else { return }
        flushTask = Task { [weak self, batchInterval] in
            try? await Task.sleep(for: batchInterval)
            guard let self, !Task.isCancelled else { return }
            self.flushTask = nil
            self.flush(limitInFlight: true)
        }
    }

    private func flush(limitInFlight: Bool) {
        guard joined, let socket, socket.status == .connected else { return }
        let room = limitInFlight ? max(0, maxInFlight - queue.inFlight.count) : Int.max
        let batch = queue.takeBatch(max: min(limitInFlight ? batchSize : Int.max, room))
        guard !batch.isEmpty else { return }
        let generation = self.generation
        for chunk in batch {
            let sequence = chunk.sequenceNumber
            socket.emitWithAck(WSEvents.Client.audioChunk, chunk.asDictionary()).timingOut(after: Self.ackTimeoutSeconds) { [weak self] data in
                let ack = ChunkAck.classify(data)
                Task { @MainActor in self?.onChunkAck(sequence, ack, generation) }
            }
        }
        if !queue.pending.isEmpty, !finishing { scheduleFlush() }
    }

    private func onChunkAck(_ sequence: Int, _ ack: ChunkAck, _ generation: Int) {
        guard generation == self.generation else { return }
        queue.settle(sequence: sequence, with: ack)
        publishQueueState()
        switch ack {
        case .accepted:
            break
        case .unauthenticated:
            if joined {
                joined = false
                joinRetries = 0
                join(generation)
            }
        case .rejected(let message):
            audioWsLog.error("chunk \(sequence) refused: \(message, privacy: .public)")
        case .noAck:
            audioWsLog.warning("chunk \(sequence) not acknowledged in time; resending")
        }
        if finishing {
            flush(limitInFlight: false)
        } else {
            scheduleFlush()
        }
    }

    private func publishQueueState() {
        heldSeconds = queue.heldSeconds
        if queue.lostChunks != reportedLostChunks {
            audioWsLog.error("audio lost: \(self.queue.lostChunks) chunks so far")
            reportedLostChunks = queue.lostChunks
            lostSeconds = queue.lostSeconds
        }
    }

    /// Desktop's stop: give a dropped link a moment to come back, then send
    /// everything waiting and wait for the acks, all within one cap.
    private func handOverBacklog() async {
        guard !queue.isEmpty, !isGivenUp else { return }
        handingOver = true
        defer { handingOver = false }
        let clock = ContinuousClock()
        let start = clock.now
        let reconnectBy = start + Self.handoverReconnectWait
        let capBy = start + Self.handoverCap
        while !(joined && socket?.status == .connected), clock.now < reconnectBy, !isGivenUp {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard joined, socket?.status == .connected else { return }
        audioWsLog.info("stop: handing over \(self.queue.count) chunks")
        flush(limitInFlight: false)
        while !queue.isEmpty, clock.now < capBy, joined {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func endStream() async -> Bool {
        guard let socket, socket.status == .connected else { return false }
        let meetingId = self.meetingId
        let ended = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            socket.emitWithAck(WSEvents.Client.audioEnd, ["meetingId": meetingId]).timingOut(after: 3) { data in
                continuation.resume(returning: ChunkAck.classify(data) == .accepted)
            }
        }
        socket.emit(WSEvents.Client.meetingLeave, ["meetingId": meetingId])
        return ended
    }

    // MARK: - Incoming

    private func emitTranscript(_ segment: LiveTranscriptSegment, _ generation: Int) {
        guard generation == self.generation else { return }
        latestTranscript = segment
        if segment.isFinal, !segment.text.isEmpty {
            transcriptHistory.append(segment)
            if transcriptHistory.count > 200 { transcriptHistory.removeFirst(transcriptHistory.count - 200) }
        }
        transcriptContinuation?.yield(segment)
    }

    private func emitSpeakerNames(_ event: LiveSpeakerNames, _ generation: Int) {
        guard generation == self.generation, event.meetingId == meetingId else { return }
        namesContinuation?.yield(event)
    }

    nonisolated static func decodeTranscript(_ payload: [String: Any]) -> LiveTranscriptSegment? {
        guard
            let id = payload["id"] as? String,
            let meetingId = payload["meetingId"] as? String,
            let text = payload["text"] as? String,
            let speaker = payload["speaker"] as? String,
            let isFinal = payload["isFinal"] as? Bool
        else { return nil }
        return LiveTranscriptSegment(
            id: id, meetingId: meetingId, text: text, speaker: speaker,
            startTime: (payload["startTime"] as? NSNumber)?.doubleValue ?? 0,
            endTime: (payload["endTime"] as? NSNumber)?.doubleValue ?? 0,
            confidence: (payload["confidence"] as? NSNumber)?.doubleValue ?? 0,
            isFinal: isFinal,
            source: payload["source"] as? String ?? "microphone",
            speakerDisplayName: payload["speakerDisplayName"] as? String
        )
    }

    nonisolated static func decodeSpeakerNames(_ payload: Any?) -> LiveSpeakerNames? {
        guard let payload = payload as? [String: Any],
              let meetingId = payload["meetingId"] as? String,
              let raw = payload["names"] as? [String: Any] else { return nil }
        let names = raw.compactMapValues { $0 as? String }
        return LiveSpeakerNames(meetingId: meetingId, names: names)
    }
}
