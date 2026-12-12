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
    /// How the samples are packed in the WAV sent to the server.
    public enum WAVEncoding: Sendable {
        /// 16-bit linear PCM.
        case pcm16
        /// G.711 μ-law, 8 bits a sample: half the bytes, same transcript.
        /// For slow links (Apple Watch over Bluetooth).
        case muLaw
    }

    public func transcribe(
        pcm16BitMono: Data,
        sampleRate: Int = 16_000,
        encoding: WAVEncoding = .pcm16,
        language: String? = nil
    ) async throws -> String {
        let wav = switch encoding {
        case .pcm16: Self.makeWAV(pcm16BitMono: pcm16BitMono, sampleRate: sampleRate)
        case .muLaw: Self.makeMuLawWAV(pcm16BitMono: pcm16BitMono, sampleRate: sampleRate)
        }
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

    /// G.711 μ-law WAV (format tag 7) from mono 16-bit signed PCM.
    public static func makeMuLawWAV(pcm16BitMono: Data, sampleRate: Int = 16_000) -> Data {
        let samples = pcm16BitMono.count / 2
        var out = Data(capacity: 58 + samples)
        func u32(_ v: UInt32) { var le = v.littleEndian; out.append(Data(bytes: &le, count: 4)) }
        func u16(_ v: UInt16) { var le = v.littleEndian; out.append(Data(bytes: &le, count: 2)) }
        out.append(contentsOf: Array("RIFF".utf8))
        u32(UInt32(4 + (8 + 18) + (8 + 4) + (8 + samples) + (samples & 1)))
        out.append(contentsOf: Array("WAVE".utf8))
        out.append(contentsOf: Array("fmt ".utf8))
        u32(18)
        u16(7) // WAVE_FORMAT_MULAW
        u16(1)
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate)) // byte rate: one byte a sample
        u16(1) // block align
        u16(8) // bits per sample
        u16(0) // extension size
        out.append(contentsOf: Array("fact".utf8))
        u32(4)
        u32(UInt32(samples))
        out.append(contentsOf: Array("data".utf8))
        u32(UInt32(samples))
        var encoded = [UInt8](repeating: 0, count: samples)
        pcm16BitMono.withUnsafeBytes { raw in
            for i in 0..<samples {
                encoded[i] = muLaw(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)))
            }
        }
        out.append(contentsOf: encoded)
        if samples & 1 == 1 { out.append(0) } // RIFF chunks are word-aligned
        return out
    }

    /// One 16-bit sample as G.711 μ-law.
    public static func muLaw(_ sample: Int16) -> UInt8 {
        let bias = 0x84
        let clip = 32_635
        var value = Int(sample)
        let sign = (value >> 8) & 0x80
        if sign != 0 { value = -value }
        value = min(value, clip) + bias
        var exponent = 7
        var mask = 0x4000
        while exponent > 0, value & mask == 0 {
            exponent -= 1
            mask >>= 1
        }
        let mantissa = (value >> (exponent + 3)) & 0x0F
        return UInt8(~(sign | (exponent << 4) | mantissa) & 0xFF)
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
