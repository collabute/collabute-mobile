import Foundation

/// Builds the running transcript from stream parts. A port of desktop's
/// `transcript-accumulator.ts`: per segment id, deltas are committed words,
/// a partial is the pending tail after them, and a final replaces both.
public struct FlowTranscriptAccumulator: Sendable {
    private struct Segment: Sendable {
        var committed = ""
        var pending = ""
        var final: String?
    }

    public init() {}

    private static let noId = "\u{0}"
    private var order: [String] = []
    private var segments: [String: Segment] = [:]

    public mutating func delta(_ delta: String, id: String?) {
        update(id) { segment in
            segment.committed += delta
            // The locked-in words came out of the pending tail; keep the rest
            // so the caption doesn't blink until the next partial arrives.
            segment.pending = Self.dropPrefix(segment.pending, delta)
        }
    }

    public mutating func partial(_ text: String, id: String?) {
        update(id) { $0.pending = text }
    }

    public mutating func final(_ text: String, id: String?) {
        update(id) { segment in
            segment.final = text
            segment.pending = ""
        }
    }

    /// Everything heard so far, including words that may still change.
    public var text: String {
        Self.join(order.compactMap { segments[$0] }.map { $0.final ?? $0.committed + $0.pending })
    }

    private mutating func update(_ id: String?, _ change: (inout Segment) -> Void) {
        let key = id ?? Self.noId
        if segments[key] == nil {
            segments[key] = Segment()
            order.append(key)
        }
        change(&segments[key]!)
    }

    private static func join(_ values: [String]) -> String {
        values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func dropPrefix(_ pending: String, _ delta: String) -> String {
        let head = delta.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(pending.drop(while: \.isWhitespace))
        guard !head.isEmpty, rest.hasPrefix(head) else { return "" }
        return String(rest.dropFirst(head.count))
    }
}
