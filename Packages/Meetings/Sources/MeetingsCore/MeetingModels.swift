import Foundation

public enum MeetingStatus: String, Codable, Sendable {
    case scheduled   = "SCHEDULED"
    case inProgress  = "IN_PROGRESS"
    case processing  = "PROCESSING"
    case transcriptReady = "TRANSCRIPT_READY"
    case completed   = "COMPLETED"
    case failed      = "FAILED"
}

public enum MeetingSource: String, Codable, Sendable {
    case manual     = "MANUAL"
    case googleMeet = "GOOGLE_MEET"
    case zoom       = "ZOOM"
}

public enum MeetingMode: String, Codable, Sendable {
    case standard    = "STANDARD"
    case meetingRoom = "MEETING_ROOM"
}

public enum MeetingParticipantAvatarSource: String, Codable, Sendable {
    case google   = "google"
    case profile  = "profile"
    case fallback = "fallback"

    /// A value added on the server later shouldn't break the meeting list.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MeetingParticipantAvatarSource(rawValue: raw) ?? .fallback
    }
}

public struct MeetingParticipantPreview: Codable, Sendable, Hashable {
    public let email: String?
    public let displayName: String?
    public let avatarUrl: String?
    public let avatarSource: MeetingParticipantAvatarSource?
}

public struct MeetingUserSummary: Codable, Sendable, Hashable {
    public let userId: String
    public let name: String?
    public let email: String?
    public let image: String?

    public var label: String { name ?? email ?? "Someone" }
}

public struct MeetingViewerAccess: Codable, Sendable, Hashable {
    /// "participant", "shared_direct" or "shared_org".
    public let kind: String
    public let sharedBy: MeetingUserSummary?
    public let canShare: Bool?
    public let canRegenerateSummary: Bool?
    public let canDelete: Bool?
}

public struct MeetingPrepFlag: Codable, Sendable, Hashable {
    /// "question" or "report".
    public let mode: String
}

public struct MeetingListItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String?
    public let source: MeetingSource
    public let status: MeetingStatus
    public let scheduledStart: Date?
    public let actualStart: Date?
    public let actualEnd: Date?
    public let createdAt: Date
    public let participantCount: Int
    public let taskCount: Int
    public let hasTranscription: Bool
    // Optional because older meeting-service builds omit `mode` from the list response.
    // Treat missing as .standard at the call site.
    public let mode: MeetingMode?
    public let participantsPreview: [MeetingParticipantPreview]?
    public let viewerAccess: MeetingViewerAccess?
    public let search: MeetingSearchMetadata?
    public var prep: MeetingPrepFlag? = nil

    public init(
        id: String, title: String?, source: MeetingSource, status: MeetingStatus,
        scheduledStart: Date?, actualStart: Date?, actualEnd: Date?, createdAt: Date,
        participantCount: Int, taskCount: Int, hasTranscription: Bool,
        mode: MeetingMode?, participantsPreview: [MeetingParticipantPreview]?,
        viewerAccess: MeetingViewerAccess?,
        search: MeetingSearchMetadata? = nil
    ) {
        self.id = id; self.title = title; self.source = source; self.status = status
        self.scheduledStart = scheduledStart; self.actualStart = actualStart; self.actualEnd = actualEnd
        self.createdAt = createdAt; self.participantCount = participantCount
        self.taskCount = taskCount; self.hasTranscription = hasTranscription
        self.mode = mode; self.participantsPreview = participantsPreview
        self.viewerAccess = viewerAccess; self.search = search
    }
}

public struct MeetingSearchMetadata: Codable, Sendable, Hashable {
    public let snippet: String
    public let matchType: String
    public let score: Double
    public let startTime: Double?
    public let endTime: Double?
    public let speakerLabel: String?
}

public struct MeetingParticipant: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let displayName: String
    public let email: String?
    public let matchedUserId: String?
    public let avatarUrl: String?
}

public struct MeetingQualitySignal: Codable, Sendable, Hashable {
    public let type: String
    public let message: String
    /// "positive", "neutral" or "warning".
    public let severity: String
}

public struct MeetingTopic: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
}

public struct MeetingDetail: Codable, Sendable, Identifiable, Hashable {
    // MeetingListItem fields
    public let id: String
    public let title: String?
    public let source: MeetingSource
    public let status: MeetingStatus
    public let scheduledStart: Date?
    public let actualStart: Date?
    public let actualEnd: Date?
    public let createdAt: Date
    public let participantCount: Int
    public let taskCount: Int
    public let hasTranscription: Bool
    // Optional because older meeting-service builds omit `mode` from the detail response.
    // Treat missing as .standard at the call site.
    public let mode: MeetingMode?
    public let participantsPreview: [MeetingParticipantPreview]?
    public let viewerAccess: MeetingViewerAccess?
    // MeetingDetail-only
    public let brief: String?
    public let participants: [MeetingParticipant]
    /// "productive", "moderate" or "needs-attention".
    public let qualityScore: String?
    public let qualitySignals: [MeetingQualitySignal]?
    public let topics: [MeetingTopic]?
    public let shareUrl: String?
}

public struct TranscriptSegmentResponse: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let text: String
    public let startTime: Double
    public let endTime: Double
    public let speakerLabel: String?
    public let speakerId: String?
    public let speakerDisplayName: String?
    public let confidence: Double?

    private enum CodingKeys: String, CodingKey {
        case id, text, startTime, endTime, speakerLabel, speakerId, speakerDisplayName, confidence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        startTime = try c.decodeIfPresent(Double.self, forKey: .startTime) ?? 0
        endTime = try c.decodeIfPresent(Double.self, forKey: .endTime) ?? startTime
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
        speakerId = try c.decodeIfPresent(String.self, forKey: .speakerId)
        speakerDisplayName = try c.decodeIfPresent(String.self, forKey: .speakerDisplayName)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        // The saved transcript has no segment ids; MeetingTranscriptResponse
        // assigns them from the line's position.
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
    }

    init(segment: TranscriptSegmentResponse, id: String) {
        self.id = id
        text = segment.text
        startTime = segment.startTime
        endTime = segment.endTime
        speakerLabel = segment.speakerLabel
        speakerId = segment.speakerId
        speakerDisplayName = segment.speakerDisplayName
        confidence = segment.confidence
    }
}

/// GET /api/meetings/:id/transcript (meeting-service transcription.service
/// getTranscription). Segments arrive in the order they were heard
/// (sequence_number); that order is kept as is.
public struct MeetingTranscriptResponse: Codable, Sendable, Hashable {
    public let id: String?
    public let meetingId: String
    public let fullText: String
    public let segments: [TranscriptSegmentResponse]
    public let durationSeconds: Double?
    public let wordCount: Int?
    public let language: String?
    public let confidence: Double?

    private enum CodingKeys: String, CodingKey {
        case id, meetingId, fullText, segments, durationSeconds, wordCount, language, confidence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        meetingId = try c.decode(String.self, forKey: .meetingId)
        fullText = try c.decodeIfPresent(String.self, forKey: .fullText) ?? ""
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        let raw = try c.decodeIfPresent([TranscriptSegmentResponse].self, forKey: .segments) ?? []
        segments = Self.withUniqueIds(raw)
    }

    /// Stored start times are float4 epoch seconds, so several lines can share
    /// one; ids made from times collide. A missing or repeated id becomes the
    /// line's position, which is stable for a saved transcript.
    static func withUniqueIds(_ segments: [TranscriptSegmentResponse]) -> [TranscriptSegmentResponse] {
        var seen = Set<String>()
        return segments.enumerated().map { index, segment in
            var id = segment.id.isEmpty ? "seg-\(index)" : segment.id
            if seen.contains(id) { id = "seg-\(index)-\(id)" }
            seen.insert(id)
            return id == segment.id ? segment : TranscriptSegmentResponse(segment: segment, id: id)
        }
    }
}

/// One page of GET /api/meetings, newest created first.
public struct MeetingPage: Sendable {
    public let meetings: [MeetingListItem]
    public let total: Int
    public let page: Int
    public let totalPages: Int

    public var hasMore: Bool { page < totalPages }
}

struct MeetingListResponse: Codable, Sendable {
    let meetings: [MeetingListItem]
    let total: Int
    let page: Int
    let limit: Int
    let totalPages: Int
}

struct MeetingSearchResponse: Codable, Sendable {
    let query: String
    let meetings: [MeetingListItem]
    let total: Int
}

public extension MeetingMode {
    static let roomExplanation = "Recorded in a room on one device. Voices are labeled Speaker 1, Speaker 2, and named when people introduce themselves."
}

// MARK: - Display helpers

public extension MeetingListItem {
    var displayTitle: String { title ?? "Untitled meeting" }

    var displayStatus: String {
        switch status {
        case .completed:  return "Completed"
        case .transcriptReady: return "Transcript ready"
        case .processing: return "Processing"
        case .inProgress: return "Live"
        case .scheduled:  return "Scheduled"
        case .failed:     return "Failed"
        }
    }

    var startDateForGrouping: Date { actualStart ?? scheduledStart ?? createdAt }

    /// Recorded on one device in a room (desktop's "Meeting Room" badge).
    var isMeetingRoom: Bool { mode == .meetingRoom }

    /// A list row for a meeting that only exists as a detail so far, such as
    /// one opened from a notification before the list has loaded it.
    init(detail: MeetingDetail) {
        self.init(
            id: detail.id, title: detail.title, source: detail.source, status: detail.status,
            scheduledStart: detail.scheduledStart, actualStart: detail.actualStart, actualEnd: detail.actualEnd,
            createdAt: detail.createdAt, participantCount: detail.participantCount, taskCount: detail.taskCount,
            hasTranscription: detail.hasTranscription, mode: detail.mode,
            participantsPreview: detail.participantsPreview, viewerAccess: detail.viewerAccess
        )
    }

    /// Synthesizes a placeholder meeting the user can navigate into the
    /// instant they tap stop — before the backend has acknowledged endMeeting
    /// or generated the title/summary. The detail screen renders skeletons
    /// against this and swaps to real content when status flips to
    /// `.transcriptReady` (via the `meeting:status-changed` WS push).
    static func processingPlaceholder(id: String, startedAt: Date) -> MeetingListItem {
        MeetingListItem(
            id: id,
            title: nil,                   // skeleton in header
            source: .manual,
            status: .processing,          // header chip = "PROCESSING"
            scheduledStart: nil,
            actualStart: startedAt,
            actualEnd: Date(),            // duration is "now − startedAt"
            createdAt: startedAt,
            participantCount: 0,
            taskCount: 0,
            hasTranscription: true,
            mode: .standard,
            participantsPreview: nil,
            viewerAccess: nil
        )
    }

    func replacing(
        title: String? = nil,
        status: MeetingStatus? = nil,
        hasTranscription: Bool? = nil,
        taskCount: Int? = nil
    ) -> MeetingListItem {
        MeetingListItem(
            id: id,
            title: title ?? self.title,
            source: source,
            status: status ?? self.status,
            scheduledStart: scheduledStart,
            actualStart: actualStart,
            actualEnd: actualEnd,
            createdAt: createdAt,
            participantCount: participantCount,
            taskCount: taskCount ?? self.taskCount,
            hasTranscription: hasTranscription ?? self.hasTranscription,
            mode: mode,
            participantsPreview: participantsPreview,
            viewerAccess: viewerAccess,
            search: search
        )
    }
}
