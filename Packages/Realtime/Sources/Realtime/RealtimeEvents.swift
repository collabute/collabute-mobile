import Foundation

/// Decoded realtime events the app reacts to.
/// Mirrors server-side payloads in
/// `collabute-meeting-service/src/websocket/websocket.types.ts`.
public enum RealtimeEvent: Sendable, Hashable {
    case inboxNotification(InboxNotification)
    case meetingStatusChanged(MeetingStatusChange)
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

public enum WireEvents {
    public static let inboxNotification   = "inbox:notification"
    public static let meetingStatusChanged = "meeting:status-changed"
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
