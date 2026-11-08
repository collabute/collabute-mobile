import Foundation

// Shapes from desktop `src/shared/types/index.ts` and meeting-service, for the
// meeting detail at desktop parity: smart actions, the trail, the prep report
// and sharing.

// MARK: - Smart actions

public struct DetectedActionSpan: Codable, Sendable, Hashable {
    public let segmentId: String?
    public let startTime: Double?
    public let endTime: Double?
    public let quote: String
}

public struct DetectedActionProposal: Codable, Sendable, Hashable {
    /// CREATE_TASK, LOG_DECISION, SAVE_NOTE, SEND_MESSAGE, ASK_AI,
    /// CREATE_CALENDAR_EVENT, CREATE_SCHEDULE.
    public let kind: String
    public let title: String
    public let body: String?
    public let destination: String?
    public let channel: String?
    public let recipientName: String?
    public let runAt: String?
}

public struct DetectedAction: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let meetingId: String
    /// COMMITMENT, DECISION, OPEN_QUESTION, FOLLOW_UP, REFERENCE, SCHEDULE.
    public let intent: String
    public let confidence: Double
    /// DIRECT or CHAT.
    public let routing: String
    /// PENDING, APPROVED, DISMISSED, DISPATCHING, EXECUTED.
    public var status: String
    public let span: DetectedActionSpan
    public let proposal: DetectedActionProposal

    public var isPending: Bool { status == "PENDING" }

    /// Desktop hides task actions (Tasks is gone) and dismissed ones.
    public var isShown: Bool { proposal.kind != "CREATE_TASK" && status != "DISMISSED" }

    public var intentLabel: String {
        switch intent {
        case "COMMITMENT": return "Commitment"
        case "DECISION": return "Decision"
        case "OPEN_QUESTION": return "Open question"
        case "FOLLOW_UP": return "Follow-up"
        case "REFERENCE": return "Reference"
        case "SCHEDULE": return "Schedule"
        default: return intent.capitalized
        }
    }

    public var approveLabel: String {
        switch proposal.kind {
        case "LOG_DECISION": return "Log decision"
        case "SAVE_NOTE": return "Save note"
        case "SEND_MESSAGE": return "Send"
        case "ASK_AI": return "Ask AI"
        case "CREATE_CALENDAR_EVENT": return "Add to calendar"
        case "CREATE_SCHEDULE": return "Schedule"
        default: return "Approve"
        }
    }
}

public struct MeetingActionsResponse: Codable, Sendable {
    public let meetingId: String
    public let actions: [DetectedAction]
    public let detectedAt: String?
}

public struct DetectedActionDispatchResponse: Codable, Sendable {
    public let success: Bool
    public let status: String
    public let messageUrl: String?
    public let messageTarget: String?
    public let chatPrompt: String?
    public let error: String?
}

// MARK: - Trail

public struct MeetingTrailOrigin: Codable, Sendable, Hashable {
    /// decision, follow_up or action.
    public let kind: String
    public let sourceId: String
    public let title: String
    public let quote: String?
    public let speaker: String?
    public let segmentId: String?
    public let startTime: Double?
}

/// One downstream step. Fields depend on `type`: ticket, message, schedule,
/// agent_run, pull_request.
public struct MeetingTrailStep: Codable, Sendable, Hashable {
    public let type: String
    public let at: String
    // ticket
    public let key: String?
    public let title: String?
    public let provider: String?
    public let status: String?
    public let assignee: String?
    // message
    public let channel: String?
    public let target: String?
    // schedule
    public let name: String?
    // agent run
    public let repoFullName: String?
    public let branch: String?
    // pull request
    public let number: Int?
    public let state: String?
    // shared
    public let url: String?
    public let agentUrl: String?

    public var summary: String {
        switch type {
        case "ticket":
            return [key, title].compactMap { $0 }.joined(separator: " · ") + (status.map { " — \($0)" } ?? "")
        case "message":
            let via = channel.map { $0 == "link" ? "Shared a link" : "Sent on \($0.capitalized)" } ?? "Sent"
            return target.map { "\(via) to \($0)" } ?? via
        case "schedule":
            return "Scheduled \(name ?? "a routine")"
        case "agent_run":
            return "Agent run on \(repoFullName ?? "a repo")" + (status.map { " — \($0.replacingOccurrences(of: "_", with: " "))" } ?? "")
        case "pull_request":
            return "Pull request" + (number.map { " #\($0)" } ?? "") + (state.map { " — \($0)" } ?? "")
        default:
            return type
        }
    }

    public var symbol: String {
        switch type {
        case "ticket": return "ticket"
        case "message": return "paperplane"
        case "schedule": return "clock.arrow.circlepath"
        case "agent_run": return "cpu"
        case "pull_request": return "arrow.triangle.pull"
        default: return "circle"
        }
    }

    public var link: URL? { (url ?? agentUrl).flatMap(URL.init(string:)) }
}

public struct MeetingTrailThread: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let origin: MeetingTrailOrigin
    public let steps: [MeetingTrailStep]
}

public struct MeetingTrailResponse: Codable, Sendable {
    public let meetingId: String
    public let threads: [MeetingTrailThread]
    public let meetingSteps: [MeetingTrailStep]
}

// MARK: - Prep report

public struct MeetingPrepSubject: Codable, Sendable, Hashable {
    /// person or company.
    public let kind: String
    public let label: String
    public let domain: String?
}

public struct MeetingPrepReport: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let calendarEventId: String
    public let meetingId: String?
    /// question or report.
    public let mode: String
    public let note: String
    public let subjects: [MeetingPrepSubject]
    public let answer: String?
    public let answeredAt: String?
    public let createdAt: String
}

struct MeetingPrepReportEnvelope: Codable, Sendable {
    let report: MeetingPrepReport?
}

// MARK: - Sharing

public struct MeetingShareLink: Codable, Sendable, Hashable {
    public let token: String
    public let shareUrl: String
    /// public or private.
    public let accessMode: String
    public let expiresAt: String
}

public struct MeetingInternalShare: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    /// direct or organization.
    public let scope: String
    public let recipient: MeetingUserSummary?
    public let sharedBy: MeetingUserSummary
    public let recipientCount: Int?
    public let canRevoke: Bool

    public var label: String {
        scope == "organization"
            ? "Everyone in your workspace"
            : (recipient?.label ?? "Someone")
    }
}
