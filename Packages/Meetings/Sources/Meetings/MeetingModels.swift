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

    private enum CodingKeys: String, CodingKey {
        case id, text, startTime, endTime, speakerLabel, speakerId, speakerDisplayName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        startTime = try c.decodeIfPresent(Double.self, forKey: .startTime) ?? 0
        endTime = try c.decodeIfPresent(Double.self, forKey: .endTime) ?? startTime
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
        speakerId = try c.decodeIfPresent(String.self, forKey: .speakerId)
        speakerDisplayName = try c.decodeIfPresent(String.self, forKey: .speakerDisplayName)
        // Some segments (older or merged transcripts) come without an id.
        id = try c.decodeIfPresent(String.self, forKey: .id)
            ?? "seg-\(Int(startTime * 1000))-\(Int(endTime * 1000))-\(speakerLabel ?? "")"
    }
}

public struct MeetingTranscriptResponse: Codable, Sendable, Hashable {
    public let meetingId: String
    public let fullText: String
    public let segments: [TranscriptSegmentResponse]
    public let durationSeconds: Double?
    public let wordCount: Int?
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
