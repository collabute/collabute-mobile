import Foundation
import SocketIO
import Observation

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

    public init(wsBaseURL: URL, token: String, meetingId: String) {
        self.wsBaseURL = wsBaseURL
        self.token = token
        self.meetingId = meetingId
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
                // Auth via HTTP header so the token never appears in a URL
                // query (polling fallback, redirect chains, proxy logs).
                .extraHeaders(["Authorization": "Bearer \(token)"]),
            ]
        )
        self.manager = manager

        let socket = manager.socket(forNamespace: "/ws")
        self.socket = socket

        installHandlers(socket)

        socket.connect()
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
        // Flush whatever is left.
        flushPending()

        if let socket, socket.status == .connected {
            socket.emit(WSEvents.Client.audioEnd, ["meetingId": meetingId])
            socket.emit(WSEvents.Client.meetingLeave, ["meetingId": meetingId])
            socket.disconnect()
        }
        flushTask?.cancel()
        flushTask = nil
        chunkQueue.removeAll(keepingCapacity: false)
        transcriptContinuation?.finish()
        manager?.disconnect()
        connectionState = .disconnected
    }

    // MARK: - Handlers

    private func installHandlers(_ socket: SocketIOClient) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            Task { @MainActor in self?.onConnect() }
        }
        socket.on(clientEvent: .disconnect) { [weak self] _, _ in
            Task { @MainActor in self?.onDisconnect() }
        }
        socket.on(clientEvent: .error) { [weak self] data, _ in
            let message = (data.first as? String) ?? "Socket error"
            Task { @MainActor in self?.onError(message) }
        }
        socket.on(clientEvent: .reconnect) { [weak self] _, _ in
            Task { @MainActor in self?.onConnect() } // rejoin on reconnect
        }
        socket.on(clientEvent: .reconnectAttempt) { [weak self] data, _ in
            let attempt = (data.first as? Int) ?? 0
            Task { @MainActor in self?.connectionState = .reconnecting(attempt: attempt) }
        }

        socket.on(WSEvents.Server.transcriptRealtime) { [weak self] data, _ in
            guard let payload = data.first as? [String: Any] else { return }
            guard let segment = Self.decodeTranscript(payload) else { return }
            Task { @MainActor in self?.emitTranscript(segment) }
        }

        socket.on(WSEvents.Server.meetingJoined) { _, _ in }
        socket.on(WSEvents.Server.error) { [weak self] data, _ in
            let message = (data.first as? [String: Any])?["message"] as? String ?? "Backend error"
            Task { @MainActor in self?.onError(message) }
        }
    }

    private func onConnect() {
        connectionState = .connected
        socket?.emit(WSEvents.Client.meetingJoin, ["meetingId": meetingId])
        if !chunkQueue.isEmpty { scheduleFlush() }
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
    }
}
