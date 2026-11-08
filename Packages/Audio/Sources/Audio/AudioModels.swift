import Foundation

/// Mirrors the backend `AudioChunkSchema` (see desktop
/// `src/shared/types/index.ts:461`). Payload is a batch of Float32 audio samples
/// encoded as base64 little-endian.
public struct AudioChunkPayload: Sendable, Hashable {
    public let meetingId: String
    public let sequenceNumber: Int
    public let source: Source
    public let timestamp: Int  // ms since epoch
    public let duration: Double
    public let sampleRate: Int
    public let channels: Int
    public let samples: Int
    public let data: String  // base64(Float32Array little-endian)

    public enum Source: String, Codable, Sendable {
        case microphone = "microphone"
        case system     = "system"
    }

    public init(
        meetingId: String, sequenceNumber: Int, source: Source,
        timestamp: Int, duration: Double, sampleRate: Int, channels: Int,
        samples: Int, data: String
    ) {
        self.meetingId = meetingId; self.sequenceNumber = sequenceNumber; self.source = source
        self.timestamp = timestamp; self.duration = duration
        self.sampleRate = sampleRate; self.channels = channels; self.samples = samples
        self.data = data
    }

    /// Dictionary form suitable for Socket.IO emit().
    public func asDictionary() -> [String: Any] {
        [
            "meetingId": meetingId,
            "sequenceNumber": sequenceNumber,
            "source": source.rawValue,
            "timestamp": timestamp,
            "duration": duration,
            "sampleRate": sampleRate,
            "channels": channels,
            "samples": samples,
            "data": data,
        ]
    }
}

/// Incoming transcript event — matches backend
/// `src/shared/types/index.ts:448 TranscriptSegment`.
public struct LiveTranscriptSegment: Sendable, Hashable, Identifiable {
    public let id: String
    public let meetingId: String
    public let text: String
    public let speaker: String  // "me" | "unknown" | "room" | "them-N"
    public let startTime: Double
    public let endTime: Double
    public let confidence: Double
    public let isFinal: Bool
    public let source: String   // "microphone" | "system"

    public init(
        id: String, meetingId: String, text: String, speaker: String,
        startTime: Double, endTime: Double, confidence: Double, isFinal: Bool, source: String
    ) {
        self.id = id; self.meetingId = meetingId; self.text = text; self.speaker = speaker
        self.startTime = startTime; self.endTime = endTime
        self.confidence = confidence; self.isFinal = isFinal; self.source = source
    }
}

/// WebSocket event names — aligned with backend `WS_EVENTS` constants in
/// desktop `src/shared/types/index.ts:1233`.
public enum WSEvents {
    public enum Client {
        public static let authenticate       = "authenticate"
        public static let meetingJoin        = "meeting:join"
        public static let meetingLeave       = "meeting:leave"
        public static let audioChunk         = "audio:chunk"
        public static let audioEnd           = "audio:end"
        public static let meetingModeDetected = "meeting:mode-detected"
        public static let userSubscribe      = "user:subscribe"
    }

    public enum Server {
        public static let meetingJoined      = "meeting:joined"
        public static let meetingStarted     = "meeting:started"
        public static let meetingModeChanged = "meeting:mode-changed"
        public static let transcriptRealtime = "transcript:realtime"
        public static let error              = "error"
    }
}
