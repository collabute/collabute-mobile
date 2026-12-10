import Foundation
import os

private let streamLog = Logger(subsystem: "com.collabute.mobile", category: "flow.stream")

/// One AI Gateway streaming-transcription session, speaking the same wire
/// protocol as `@ai-sdk/gateway` (`createGatewayTranscriptionStream`):
/// - WebSocket subprotocols `ai-gateway-transcription.v1` and `ai-gateway-auth.<token>`;
/// - a JSON start frame `{type: "transcription-stream.start", inputAudioFormat}`;
/// - binary 16-bit little-endian mono PCM frames (64 KB at most);
/// - `{type: "transcription-stream.audio-done"}` when the audio ends;
/// - server JSON parts: `transcript-delta`, `transcript-partial`,
///   `transcript-final`, `finish`, `error`.
public actor FlowTranscriptionStream {
    public enum Event: Sendable {
        /// Everything heard so far in this stream.
        case heard(String)
        /// The stream finished, with its full text.
        case finished(String)
        case failed(String)
    }

    public static let sampleRate = 24_000
    private static let maxFrameBytes = 64 * 1024

    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let task: URLSessionWebSocketTask
    private let language: String?

    private var transcript = FlowTranscriptAccumulator()
    private var done = false
    private var bytesSent = 0
    private var partsReceived = 0
    private var partTypes: [String: Int] = [:]
    private var peak: Int16 = 0

    public var stats: (bytes: Int, parts: Int) { (bytesSent, partsReceived) }
    /// Debug summary: part types seen and the loudest sample sent.
    public var summary: String {
        partTypes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") + " peak=\(peak)"
    }

    public init(url: URL, token: String, language: String? = nil) {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        self.events = stream
        self.continuation = continuation
        self.language = language
        self.task = URLSession.shared.webSocketTask(
            with: url,
            protocols: ["ai-gateway-transcription.v1", "ai-gateway-auth.\(token)"]
        )
    }

    public func open() async throws {
        task.resume()
        var start: [String: Any] = [
            "type": "transcription-stream.start",
            "inputAudioFormat": ["type": "audio/pcm", "rate": Self.sampleRate],
        ]
        // Only when the user picked a language: it locks the model to it.
        if let language {
            start["providerOptions"] = ["azure": ["language": language]]
        }
        let data = try JSONSerialization.data(withJSONObject: start)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
        Task { await self.receiveLoop() }
    }

    public func send(_ pcm: Data) async {
        guard !done else { return }
        pcm.withUnsafeBytes { raw in
            for sample in raw.bindMemory(to: Int16.self) { peak = max(peak, sample == .min ? .max : abs(sample)) }
        }
        var offset = 0
        while offset < pcm.count {
            let end = min(offset + Self.maxFrameBytes, pcm.count)
            do {
                try await task.send(.data(pcm.subdata(in: offset..<end)))
            } catch {
                let ns = error as NSError
                FlowDiagnostics.note("stream send failed: \(ns.domain) \(ns.code), close \(task.closeCode.rawValue), sent \(bytesSent) bytes")
                fail("Lost the connection while listening.")
                return
            }
            bytesSent += end - offset
            offset = end
        }
    }

    public func finishAudio() async {
        guard !done else { return }
        try? await task.send(.string(#"{"type":"transcription-stream.audio-done"}"#))
    }

    public func close() {
        done = true
        task.cancel(with: .normalClosure, reason: nil)
        continuation.finish()
    }

    /// What has been heard so far, in order.
    public var text: String { transcript.text }

    // MARK: - Receiving

    private func receiveLoop() async {
        while !done {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                if !done {
                    let ns = error as NSError
                    FlowDiagnostics.note("stream receive failed: \(ns.domain) \(ns.code), close \(task.closeCode.rawValue) \(String(decoding: task.closeReason ?? Data(), as: UTF8.self).prefix(200)), sent \(bytesSent) bytes, \(partsReceived) parts")
                    fail("The transcription stream closed early.")
                }
                return
            }
            switch message {
            case .string(let s): handle(Data(s.utf8))
            case .data(let d): handle(d)
            @unknown default: continue
            }
        }
    }

    private func handle(_ data: Data) {
        guard let part = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = part["type"] as? String else { return }
        partsReceived += 1
        partTypes[type, default: 0] += 1
        switch type {
        case "transcript-delta":
            guard let delta = part["delta"] as? String else { return }
            transcript.delta(delta, id: part["id"] as? String)
            continuation.yield(.heard(text))
        case "transcript-partial":
            guard let value = part["text"] as? String else { return }
            transcript.partial(value, id: part["id"] as? String)
            continuation.yield(.heard(text))
        case "transcript-final":
            guard let value = part["text"] as? String else { return }
            transcript.final(value, id: part["id"] as? String)
            continuation.yield(.heard(text))
        case "finish":
            FlowDiagnostics.note("stream finish after \(bytesSent) bytes, \(partsReceived) parts")
            let finalText = (part["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            done = true
            continuation.yield(.finished(finalText.isEmpty ? text : finalText))
            continuation.finish()
            task.cancel(with: .normalClosure, reason: nil)
        case "error":
            let error = part["error"] as? [String: Any]
            let message = error?["message"] as? String ?? "Transcription failed."
            streamLog.error("flow stream error type=\(error?["type"] as? String ?? "?", privacy: .public)")
            FlowDiagnostics.note("stream error part: \(error?["type"] as? String ?? "?") \(message.prefix(200))")
            fail(message)
        default:
            return
        }
    }

    private func fail(_ message: String) {
        guard !done else { return }
        done = true
        continuation.yield(.failed(message))
        continuation.finish()
        task.cancel(with: .goingAway, reason: nil)
    }
}
