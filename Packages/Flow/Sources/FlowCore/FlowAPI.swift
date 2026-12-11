import Foundation
import Networking

/// The gateway calls Flow makes. Same contract as desktop Flow:
/// - `POST /api/ai/voice-token` mints a short-lived AI Gateway transcription
///   token (gateway `edge/gateway/voice-token.service.ts`).
/// - `POST /api/ai/dictation-clean` tidies what was heard
///   (gateway `intelligence/ai/dictation-clean.ts`: at most 8 segments of 600 characters).
public struct FlowAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public struct VoiceToken: Decodable, Sendable {
        public let token: String
        public let url: String?
        public let model: String

        public init(token: String, url: String?, model: String) {
            self.token = token
            self.url = url
            self.model = model
        }

        /// The transcription WebSocket. The gateway sends it; otherwise build it
        /// the way the AI SDK does.
        public var webSocketURL: URL? {
            if let url, let parsed = URL(string: url) { return parsed }
            var components = URLComponents(string: "wss://ai-gateway.vercel.sh/v4/ai/transcription-model")
            components?.queryItems = [URLQueryItem(name: "ai-model-id", value: model)]
            return components?.url
        }
    }

    private struct EmptyBody: Encodable, Sendable {}

    public func voiceToken() async throws -> VoiceToken {
        try await client.post("/api/ai/voice-token", body: EmptyBody())
    }

    // MARK: - Recorded-audio transcription (HTTPS REST — watchOS safe)

    private struct TranscribeBody: Encodable, Sendable {
        let audio: String
        let language: String?
    }

    private struct TranscribeResult: Decodable, Sendable {
        let text: String
    }

    /// Transcribes a finished mono 16-bit PCM recording over HTTPS REST
    /// (`POST /api/ai/flow-transcribe`), avoiding WebSocket NECP restrictions
    /// on watchOS. Wraps the PCM samples in a standard RIFF/WAVE header.
    public func transcribe(pcm16BitMono: Data, sampleRate: Int = 16_000, language: String? = nil) async throws -> String {
        let wav = Self.makeWAV(pcm16BitMono: pcm16BitMono, sampleRate: sampleRate)
        let body = TranscribeBody(audio: wav.base64EncodedString(), language: language)
        let result: TranscribeResult = try await client.post("/api/ai/flow-transcribe", body: body)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Prepends a standard 44-byte little-endian RIFF/WAVE header to mono
    /// 16-bit signed linear PCM samples.
    public static func makeWAV(pcm16BitMono: Data, sampleRate: Int = 16_000) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(min(pcm16BitMono.count, Int(UInt32.max) - 36))
        let riffSize = 36 + dataSize

        var header = Data(capacity: 44 + Int(dataSize))
        header.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        var le = riffSize.littleEndian
        header.append(Data(bytes: &le, count: 4))
        header.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        var fmtSize = UInt32(16).littleEndian
        header.append(Data(bytes: &fmtSize, count: 4))
        var audioFormat = UInt16(1).littleEndian // PCM
        header.append(Data(bytes: &audioFormat, count: 2))
        var ch = channels.littleEndian
        header.append(Data(bytes: &ch, count: 2))
        var sr = UInt32(sampleRate).littleEndian
        header.append(Data(bytes: &sr, count: 4))
        var br = byteRate.littleEndian
        header.append(Data(bytes: &br, count: 4))
        var ba = blockAlign.littleEndian
        header.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample.littleEndian
        header.append(Data(bytes: &bps, count: 2))
        header.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        var ds = dataSize.littleEndian
        header.append(Data(bytes: &ds, count: 4))
        header.append(pcm16BitMono.prefix(Int(dataSize)))
        return header
    }

    // MARK: - Clean-up

    public static let maxSegmentChars = 600
    public static let maxSegmentsPerRequest = 8
    /// Desktop skips the clean-up for very short dictations.
    public static let minWordsToClean = 6

    private struct CleanBody: Encodable, Sendable {
        struct Segment: Encodable, Sendable {
            let id: String
            let text: String
        }
        struct Context: Encodable, Sendable {
            let app: String
            let style: String
        }
        let segments: [Segment]
        let context: Context
    }

    private struct CleanResult: Decodable, Sendable {
        struct Segment: Decodable, Sendable {
            let id: String
            let text: String
        }
        let segments: [Segment]
    }

    /// Returns the cleaned text. Short dictations come back unchanged.
    public func clean(_ text: String, app: String = "iOS") async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: \.isWhitespace).count
        guard words >= Self.minWordsToClean else { return trimmed }

        let pieces = Self.segments(trimmed)
        var cleaned: [String] = []
        var start = 0
        while start < pieces.count {
            let batch = Array(pieces[start..<min(start + Self.maxSegmentsPerRequest, pieces.count)])
            let body = CleanBody(
                segments: batch.enumerated().map { CleanBody.Segment(id: "s\(start + $0.offset)", text: $0.element) },
                context: .init(app: app, style: "default")
            )
            let result: CleanResult = try await client.post("/api/ai/dictation-clean", body: body)
            let byId = Dictionary(result.segments.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
            for (offset, original) in batch.enumerated() {
                cleaned.append(byId["s\(start + offset)"] ?? original)
            }
            start += Self.maxSegmentsPerRequest
        }
        return cleaned.joined(separator: " ")
    }

    /// Splits text into pieces of at most `maxSegmentChars`, at sentence ends
    /// where possible, then at spaces.
    public static func segments(_ text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let s = sentence?.trimmingCharacters(in: .whitespaces), !s.isEmpty { sentences.append(s) }
        }
        if sentences.isEmpty { sentences = [text] }

        var out: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { out.append(current) }
            current = ""
        }
        for sentence in sentences {
            if sentence.count > maxSegmentChars {
                flush()
                var piece = ""
                for word in sentence.split(separator: " ") {
                    if piece.count + word.count + 1 > maxSegmentChars {
                        out.append(piece)
                        piece = ""
                    }
                    piece += piece.isEmpty ? String(word) : " " + word
                }
                if !piece.isEmpty { out.append(piece) }
            } else if current.count + sentence.count + 1 > maxSegmentChars {
                flush()
                current = sentence
            } else {
                current += current.isEmpty ? sentence : " " + sentence
            }
        }
        flush()
        return out
    }
}
