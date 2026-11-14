import Foundation

/// The live transcript of one recording, built the way desktop's
/// `live-transcript-cache.ts` does:
/// - a line (segment id) is updated in place as interim words arrive;
/// - a final with no words removes its line instead of leaving a blank row;
/// - a late interim never replaces the final that settled its line;
/// - meeting-room voices get the latest live name, unless the line already
///   has one of its own.
public struct LiveTranscript: Sendable, Equatable {
    public let meetingId: String
    public private(set) var lines: [LiveTranscriptSegment] = []
    public private(set) var speakerNames: [String: String] = [:]
    private let maxLines: Int

    public init(meetingId: String, maxLines: Int = 300) {
        self.meetingId = meetingId
        self.maxLines = max(1, maxLines)
    }

    /// Applies one `transcript:realtime` segment. Returns false when nothing
    /// changed (another meeting, a late interim, a clear for an unknown line).
    @discardableResult
    public mutating func upsert(_ segment: LiveTranscriptSegment) -> Bool {
        guard segment.meetingId == meetingId else { return false }
        let existing = lines.lastIndex { $0.id == segment.id }
        if segment.isFinal, segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let existing else { return false }
            lines.remove(at: existing)
            return true
        }
        let named = Self.name(segment, with: speakerNames)
        guard let existing else {
            lines.append(named)
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
            return true
        }
        if !segment.isFinal, lines[existing].isFinal { return false }
        lines[existing] = named
        return true
    }

    /// Applies a full `transcript:speaker-names` map to the lines shown and
    /// to later lines from the same voices. Ignores other meetings.
    @discardableResult
    public mutating func apply(_ event: LiveSpeakerNames) -> Bool {
        guard event.meetingId == meetingId else { return false }
        speakerNames = event.names
        var changed = false
        for index in lines.indices {
            let named = Self.name(lines[index], with: event.names)
            if named != lines[index] {
                lines[index] = named
                changed = true
            }
        }
        return changed
    }

    /// Settled lines with words: what counts as speech having been heard.
    public var hasFinalSpeech: Bool {
        lines.contains { $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func name(_ segment: LiveTranscriptSegment, with names: [String: String]) -> LiveTranscriptSegment {
        if let own = segment.speakerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty {
            return segment
        }
        guard let name = names[segment.speaker]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return segment
        }
        return segment.named(name)
    }
}
