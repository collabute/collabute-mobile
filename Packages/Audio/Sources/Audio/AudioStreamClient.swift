import Foundation
import SocketIO
import Observation
import OSLog

private let audioWsLog = Logger(subsystem: "com.collabute.mobile", category: "AudioStream")

/// Socket.IO wrapper mirroring the desktop's `AudioStreamClient`.
///
/// - Connects to `${COLLABUTE_WS_URL}/ws` with `auth: { token }`
///   (sent via `connect(withPayload:)`).
/// - Joins a meeting room with `meeting:join`.
/// - Buffers chunks in a bounded queue (max 100 — drops oldest on overflow).
/// - Flushes in batches of 5 every 50 ms.
/// - Emits incoming `transcript:realtime` segments via an `AsyncStream`.
/// - Auto-reconnects up to 5 attempts; rejoins meeting room after reconnect.
@MainActor
@Observable
public final class AudioStreamClient {

    public enum ConnectionState: Equatable, Sendable {
        case disconnected, connecting, connected, reconnecting(attempt: Int), failed(String)
    }

    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var latestTranscript: LiveTranscriptSegment?
    public private(set) var transcriptHistory: [LiveTranscriptSegment] = []

    private let wsBaseURL: URL
    private let token: String
    private let meetingId: String
    private let diarize: Bool

    private var manager: SocketManager?
    private var socket: SocketIOClient?

    // Batching
    private var chunkQueue: [AudioChunkPayload] = []
    private let maxQueueSize = 100
    private let batchSize = 5
    private let batchIntervalMs: UInt64 = 50
    private var flushTask: Task<Void, Never>?

    // Continuation for incoming transcripts
    private var transcriptContinuation: AsyncStream<LiveTranscriptSegment>.Continuation?

    public init(wsBaseURL: URL, token: String, meetingId: String, diarize: Bool = true) {
        self.wsBaseURL = wsBaseURL
        self.token = token
        self.meetingId = meetingId
        self.diarize = diarize
    }

    // MARK: - Public API

    public func transcripts() -> AsyncStream<LiveTranscriptSegment> {
        AsyncStream { cont in
            self.transcriptContinuation = cont
            cont.onTermination = { [weak self] _ in
                Task { @MainActor in self?.transcriptContinuation = nil }
            }
        }
    }

    public func connect() async {
        if socket?.status == .connected { return }

        connectionState = .connecting

        audioWsLog.info("connect → \(self.wsBaseURL.absoluteString, privacy: .public) meeting=\(self.meetingId, privacy: .public)")

        let manager = SocketManager(
            socketURL: wsBaseURL,
            config: [
                .forceWebsockets(true),
                .reconnects(true),
                .reconnectAttempts(5),
                .reconnectWait(1),
                .reconnectWaitMax(5),
                .compress,
                .log(false),
            ]
        )
        self.manager = manager

        let socket = manager.socket(forNamespace: "/ws")
        self.socket = socket

        installHandlers(socket)

        // Meeting-service reads `client.handshake.auth.token`; the Authorization
        // header path doesn't exist server-side. forceWebsockets(true) prevents
        // the polling fallback that would put this in a URL query.
        socket.connect(withPayload: ["token": token])
    }

    public func sendChunk(_ payload: AudioChunkPayload) {
        guard socket?.status != .notConnected else { return }
        chunkQueue.append(payload)
        if chunkQueue.count > maxQueueSize {
            chunkQueue.removeFirst(chunkQueue.count - maxQueueSize)
        }
        scheduleFlush()
    }

    /// Signal the end of the audio stream and leave the meeting room.
    public func finishAndDisconnect() async {
        flushTask?.cancel()
        flushTask = nil
        flushAllPending()

        if let socket, socket.status == .connected {
            socket.emit(WSEvents.Client.audioEnd, ["meetingId": meetingId])
            socket.emit(WSEvents.Client.meetingLeave, ["meetingId": meetingId])
            socket.disconnect()
        }
        chunkQueue.removeAll(keepingCapacity: false)
        transcriptContinuation?.finish()
        manager?.disconnect()
        connectionState = .disconnected
    }

    // MARK: - Handlers

    private func installHandlers(_ socket: SocketIOClient) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            audioWsLog.info("socket .connect")
            Task { @MainActor in self?.onConnect() }
        }
        socket.on(clientEvent: .disconnect) { [weak self] data, _ in
            let reason = (data.first as? String) ?? "unknown"
            audioWsLog.info("socket .disconnect reason=\(reason, privacy: .public)")
            Task { @MainActor in self?.onDisconnect() }
        }
        socket.on(clientEvent: .error) { [weak self] data, _ in
            let message = (data.first as? String) ?? "Socket error"
            audioWsLog.error("socket .error: \(message, privacy: .public)")
            Task { @MainActor in self?.onError(message) }
        }
        socket.on(clientEvent: .reconnect) { [weak self] _, _ in
            audioWsLog.info("socket .reconnect → rejoining meeting")
            Task { @MainActor in self?.onConnect() } // rejoin on reconnect
        }
        socket.on(clientEvent: .reconnectAttempt) { [weak self] data, _ in
            let attempt = (data.first as? Int) ?? 0
            audioWsLog.info("socket .reconnectAttempt attempt=\(attempt)")
            Task { @MainActor in self?.connectionState = .reconnecting(attempt: attempt) }
        }

        socket.on(WSEvents.Server.transcriptRealtime) { [weak self] data, _ in
            guard let payload = data.first as? [String: Any] else {
                audioWsLog.warning("transcript:realtime with non-dict payload")
                return
            }
            guard let segment = Self.decodeTranscript(payload) else {
                audioWsLog.warning("transcript:realtime decode failed — keys: \(payload.keys.joined(separator: ","), privacy: .public)")
                return
            }
            audioWsLog.info("transcript isFinal=\(segment.isFinal) \"\(segment.text.prefix(40), privacy: .private)\"")
            Task { @MainActor in self?.emitTranscript(segment) }
        }

        socket.on(WSEvents.Server.meetingJoined) { data, _ in
            audioWsLog.info("meeting:joined ack received")
            _ = data
        }
        socket.on(WSEvents.Server.error) { [weak self] data, _ in
            let message = (data.first as? [String: Any])?["message"] as? String ?? "Backend error"
            audioWsLog.error("server error event: \(message, privacy: .public)")
            Task { @MainActor in self?.onError(message) }
        }
    }

    private func onConnect() {
        connectionState = .connected
        audioWsLog.info("emit meeting:join meetingId=\(self.meetingId, privacy: .public) diarize=\(self.diarize)")
        socket?.emit(WSEvents.Client.meetingJoin, [
            "meetingId": meetingId,
            "diarize": diarize,
        ])
        if !chunkQueue.isEmpty {
            audioWsLog.info("draining queued chunks=\(self.chunkQueue.count)")
            scheduleFlush()
        }
    }

    private func onDisconnect() {
        connectionState = .disconnected
    }

    private func onError(_ message: String) {
        connectionState = .failed(message)
    }

    private func emitTranscript(_ segment: LiveTranscriptSegment) {
        latestTranscript = segment
        if segment.isFinal {
            transcriptHistory.append(segment)
            if transcriptHistory.count > 200 { transcriptHistory.removeFirst(transcriptHistory.count - 200) }
        }
        transcriptContinuation?.yield(segment)
    }

    private static func decodeTranscript(_ payload: [String: Any]) -> LiveTranscriptSegment? {
        guard
            let id = payload["id"] as? String,
            let meetingId = payload["meetingId"] as? String,
            let text = payload["text"] as? String,
            let speaker = payload["speaker"] as? String,
            let startTime = payload["startTime"] as? Double,
            let endTime = payload["endTime"] as? Double,
            let confidence = payload["confidence"] as? Double,
            let isFinal = payload["isFinal"] as? Bool,
            let source = payload["source"] as? String
        else { return nil }
        return LiveTranscriptSegment(
            id: id, meetingId: meetingId, text: text, speaker: speaker,
            startTime: startTime, endTime: endTime,
            confidence: confidence, isFinal: isFinal, source: source
        )
    }

    // MARK: - Batching

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.batchIntervalMs * 1_000_000)
            await MainActor.run {
                self.flushPending()
                self.flushTask = nil
                if !self.chunkQueue.isEmpty { self.scheduleFlush() }
            }
        }
    }

    private func flushPending() {
        guard let socket, socket.status == .connected else { return }
        let toSend = Array(chunkQueue.prefix(batchSize))
        if toSend.isEmpty { return }
        chunkQueue.removeFirst(min(batchSize, chunkQueue.count))

        for chunk in toSend {
            socket.emit(WSEvents.Client.audioChunk, chunk.asDictionary())
        }
        audioWsLog.debug("flushed \(toSend.count) chunks seq=\(toSend.last?.sequenceNumber ?? -1)")
    }

    private func flushAllPending() {
        guard let socket, socket.status == .connected else { return }
        let toSend = chunkQueue
        guard !toSend.isEmpty else { return }
        chunkQueue.removeAll(keepingCapacity: true)
        for chunk in toSend {
            socket.emit(WSEvents.Client.audioChunk, chunk.asDictionary())
        }
        audioWsLog.debug("drained \(toSend.count) chunks before disconnect seq=\(toSend.last?.sequenceNumber ?? -1)")
    }
}
