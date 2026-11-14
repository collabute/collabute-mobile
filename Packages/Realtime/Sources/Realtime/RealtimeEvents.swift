import Foundation

/// Decoded realtime events the app reacts to.
/// Mirrors server-side payloads in
/// `collabute-meeting-service/src/websocket/websocket.types.ts`.
public enum RealtimeEvent: Sendable, Hashable {
    case inboxNotification(InboxNotification)
    case meetingStatusChanged(MeetingStatusChange)
    case meetingOverviewStarted(MeetingOverviewStarted)
    case meetingOverviewDelta(MeetingOverviewDelta)
    case meetingOverviewCompleted(MeetingOverviewCompleted)
    case meetingOverviewFailed(MeetingOverviewFailed)
    case meetingShareReady(meetingId: String, title: String, formattedMessage: String)
    case taskUpdated(taskId: String, status: String, updatedAt: Date?)
    case taskExtracted(meetingId: String, taskId: String, title: String, assigneeName: String?, priority: String)
    case suggestionReady(id: String, contextType: String, contextId: String, preview: String)
    case calendarReminder(eventId: String, title: String, minutesUntil: Int, meetingUrl: String?)
}

/// `inbox:notification` payload.
public struct InboxNotification: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    public let title: String
    public let description: String?
    public let type: String
    public let sourceType: String?
    public let sourceId: String?
    public let actionUrl: String?
    public var read: Bool
    public let createdAt: Date

    public init(
        id: String, title: String, description: String?, type: String,
        sourceType: String?, sourceId: String?, actionUrl: String?,
        read: Bool, createdAt: Date
    ) {
        self.id = id; self.title = title; self.description = description; self.type = type
        self.sourceType = sourceType; self.sourceId = sourceId; self.actionUrl = actionUrl
        self.read = read; self.createdAt = createdAt
    }
}

/// `meeting:status-changed` payload.
public struct MeetingStatusChange: Sendable, Hashable, Codable {
    public let meetingId: String
    public let title: String
    public let previousStatus: String
    public let newStatus: String

    public init(meetingId: String, title: String, previousStatus: String, newStatus: String) {
        self.meetingId = meetingId
        self.title = title
        self.previousStatus = previousStatus
        self.newStatus = newStatus
    }
}

/// `meeting:overview-started` payload.
public struct MeetingOverviewStarted: Sendable, Hashable, Codable {
    public let meetingId: String

    public init(meetingId: String) {
        self.meetingId = meetingId
    }
}

/// `meeting:overview-delta` payload.
public struct MeetingOverviewDelta: Sendable, Hashable, Codable {
    public let meetingId: String
    public let sequence: Int
    public let text: String

    public init(meetingId: String, sequence: Int, text: String) {
        self.meetingId = meetingId
        self.sequence = sequence
        self.text = text
    }
}

/// `meeting:overview-completed` payload.
public struct MeetingOverviewCompleted: Sendable, Hashable, Codable {
    public let meetingId: String
    public let title: String
    public let brief: String
    public let aiModel: String

    public init(meetingId: String, title: String, brief: String, aiModel: String) {
        self.meetingId = meetingId
        self.title = title
        self.brief = brief
        self.aiModel = aiModel
    }
}

/// `meeting:overview-failed` payload.
public struct MeetingOverviewFailed: Sendable, Hashable, Codable {
    public let meetingId: String
    public let message: String

    public init(meetingId: String, message: String) {
        self.meetingId = meetingId
        self.message = message
    }
}

/// App-local streaming state assembled from overview start/delta/completion events.
public struct MeetingOverviewStreamState: Sendable, Hashable {
    public let meetingId: String
    public var sequence: Int
    public var text: String
    public var title: String?
    public var aiModel: String?
    public var isStreaming: Bool
    public var errorMessage: String?

    public init(
        meetingId: String,
        sequence: Int = -1,
        text: String = "",
        title: String? = nil,
        aiModel: String? = nil,
        isStreaming: Bool = false,
        errorMessage: String? = nil
    ) {
        self.meetingId = meetingId
        self.sequence = sequence
        self.text = text
        self.title = title
        self.aiModel = aiModel
        self.isStreaming = isStreaming
        self.errorMessage = errorMessage
    }
}

public enum WireEvents {
    public static let inboxNotification   = "inbox:notification"
    public static let meetingStatusChanged = "meeting:status-changed"
    public static let meetingOverviewStarted = "meeting:overview-started"
    public static let meetingOverviewDelta = "meeting:overview-delta"
    public static let meetingOverviewCompleted = "meeting:overview-completed"
    public static let meetingOverviewFailed = "meeting:overview-failed"
    public static let meetingStarted      = "meeting:started"
    public static let meetingEnded        = "meeting:ended"
    public static let meetingShareReady   = "meeting:share-ready"
    public static let taskUpdated         = "task:updated"
    public static let taskExtracted       = "task:extracted"
    public static let suggestionReady     = "suggestion:ready"
    public static let calendarReminder    = "calendar:event-reminder"
    public static let notificationSent    = "notification:sent"
    public static let error               = "error"
}

/// Turns Socket.IO payloads (`[String: Any]` from JSON) into `RealtimeEvent`s.
/// Unknown keys are ignored and a payload missing a required field is
/// dropped, so additive server changes never break decoding.
public enum RealtimeEventDecoder {
    static let subscribedEvents: [String] = [
        WireEvents.inboxNotification,
        WireEvents.meetingStatusChanged,
        WireEvents.meetingOverviewStarted,
        WireEvents.meetingOverviewDelta,
        WireEvents.meetingOverviewCompleted,
        WireEvents.meetingOverviewFailed,
        WireEvents.meetingShareReady,
        WireEvents.taskUpdated,
        WireEvents.taskExtracted,
        WireEvents.suggestionReady,
        WireEvents.calendarReminder,
    ]

    public static func decode(event: String, payload: Any?) -> RealtimeEvent? {
        guard let dict = payload as? [String: Any] else { return nil }
        func string(_ key: String) -> String? {
            guard let value = dict[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        func int(_ key: String) -> Int? {
            if let value = dict[key] as? Int { return value }
            if let value = dict[key] as? Double, value.rounded() == value { return Int(value) }
            return nil
        }

        switch event {
        case WireEvents.inboxNotification:
            guard let id = string("id"), let title = dict["title"] as? String,
                  let type = string("type"), let createdAt = string("createdAt").flatMap(date) else { return nil }
            return .inboxNotification(InboxNotification(
                id: id, title: title, description: dict["description"] as? String, type: type,
                sourceType: string("sourceType"), sourceId: string("sourceId"), actionUrl: string("actionUrl"),
                read: dict["read"] as? Bool ?? false, createdAt: createdAt
            ))
        case WireEvents.meetingStatusChanged:
            guard let meetingId = string("meetingId"), let previous = string("previousStatus"),
                  let next = string("newStatus") else { return nil }
            return .meetingStatusChanged(.init(
                meetingId: meetingId, title: dict["title"] as? String ?? "",
                previousStatus: previous, newStatus: next
            ))
        case WireEvents.meetingOverviewStarted:
            guard let meetingId = string("meetingId") else { return nil }
            return .meetingOverviewStarted(.init(meetingId: meetingId))
        case WireEvents.meetingOverviewDelta:
            guard let meetingId = string("meetingId"), let sequence = int("sequence"),
                  let text = dict["text"] as? String else { return nil }
            return .meetingOverviewDelta(.init(meetingId: meetingId, sequence: sequence, text: text))
        case WireEvents.meetingOverviewCompleted:
            guard let meetingId = string("meetingId"), let brief = dict["brief"] as? String else { return nil }
            return .meetingOverviewCompleted(.init(
                meetingId: meetingId, title: dict["title"] as? String ?? "Your meeting",
                brief: brief, aiModel: dict["aiModel"] as? String ?? ""
            ))
        case WireEvents.meetingOverviewFailed:
            guard let meetingId = string("meetingId") else { return nil }
            return .meetingOverviewFailed(.init(meetingId: meetingId, message: dict["message"] as? String ?? ""))
        case WireEvents.meetingShareReady:
            guard let meetingId = string("meetingId"), let formatted = dict["formattedMessage"] as? String else { return nil }
            return .meetingShareReady(meetingId: meetingId, title: dict["title"] as? String ?? "your meeting", formattedMessage: formatted)
        case WireEvents.taskUpdated:
            guard let taskId = string("taskId"), let status = string("status") else { return nil }
            return .taskUpdated(taskId: taskId, status: status, updatedAt: string("updatedAt").flatMap(date))
        case WireEvents.taskExtracted:
            guard let meetingId = string("meetingId"), let task = dict["task"] as? [String: Any],
                  let taskId = task["id"] as? String, !taskId.isEmpty,
                  let title = task["title"] as? String else { return nil }
            return .taskExtracted(
                meetingId: meetingId, taskId: taskId, title: title,
                assigneeName: task["assigneeName"] as? String, priority: task["priority"] as? String ?? "medium"
            )
        case WireEvents.suggestionReady:
            guard let id = string("id"), let contextType = string("contextType"),
                  let contextId = string("contextId"), let preview = dict["preview"] as? String else { return nil }
            return .suggestionReady(id: id, contextType: contextType, contextId: contextId, preview: preview)
        case WireEvents.calendarReminder:
            guard let eventId = string("eventId"), let title = dict["title"] as? String,
                  let minutesUntil = int("minutesUntil") else { return nil }
            return .calendarReminder(eventId: eventId, title: title, minutesUntil: minutesUntil, meetingUrl: string("meetingUrl"))
        default:
            return nil
        }
    }

    private static func date(_ raw: String) -> Date? {
        if let date = try? Date(raw, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return date }
        return try? Date(raw, strategy: .iso8601)
    }
}
