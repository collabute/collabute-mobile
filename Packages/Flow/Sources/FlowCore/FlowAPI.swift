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
