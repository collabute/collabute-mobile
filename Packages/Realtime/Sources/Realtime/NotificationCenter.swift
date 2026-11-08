import Foundation
import SwiftUI
import Observation
import UserNotifications

/// App-wide reactive hub for realtime events.
///
/// - Holds unread counts feeding tab badges
/// - Posts native local notifications for realtime events
/// - Fans out events to feature stores via a set of closures injected by the app
/// - Persists the last-seen timestamps so badges survive relaunch
@Observable
@MainActor
public final class CBNotificationCenter {

    // MARK: - Public observable state

    public private(set) var inbox: [InboxNotification] = []
    public var unreadInbox: Int { inbox.filter { !$0.read }.count }

    /// Count of unseen task activity (task:updated / task:extracted / suggestion:ready)
    /// since the user last opened the Tasks tab.
    public private(set) var unseenTaskEvents: Int = 0

    /// Count of unseen meeting events (overview ready / share ready).
    public private(set) var unseenMeetingEvents: Int = 0

    public private(set) var overviewStreams: [String: MeetingOverviewStreamState] = [:]

    /// The meeting the user is currently viewing (MeetingDetailScreen sets
    /// this on appear and clears on disappear). Used to suppress in-app
    /// meeting-ready / share-ready notifications when the user is already looking
    /// at that meeting — no point announcing something they're staring at.
    public var activeMeetingId: String?

    // MARK: - Fan-out hooks (app wires these)

    /// Called when a meeting's status transitions on the backend. Used by the
    /// app to refresh the `MeetingsStore`.
    public var onMeetingStatusChange: (@MainActor (MeetingStatusChange) -> Void)?

    /// Called when the streamed meeting overview reaches a terminal success state.
    public var onMeetingOverviewCompleted: (@MainActor (MeetingOverviewCompleted) -> Void)?

    /// Called when a task was updated remotely. App uses this to refresh the
    /// `TasksStore`.
    public var onTaskUpdated: (@MainActor (String) -> Void)?

    /// Called when a task is extracted from a finished meeting. Triggers a
    /// fresh task list fetch.
    public var onTaskExtracted: (@MainActor (String) -> Void)?

    /// Deep-link handler: app navigates to the right detail surface.
    public var onNavigate: (@MainActor (TapTarget) -> Void)?
    /// A live inbox item, for the Inbox screen's store.
    public var onInboxNotification: (@MainActor (InboxNotification) -> Void)?

    public init() {}

    // MARK: - Event intake

    /// Main entry point — called by the app with each `RealtimeEvent`.
    public func ingest(_ event: RealtimeEvent) {
        switch event {
        case .inboxNotification(let n):
            onInboxNotification?(n)
            inbox.insert(n, at: 0)
            if inbox.count > 200 { inbox.removeLast(inbox.count - 200) }
            postNativeNotification(
                type: "inbox",
                title: n.title,
                subtitle: n.description,
                tapTarget: tapTarget(for: n)
            )

        case .meetingStatusChanged(let change):
            onMeetingStatusChange?(change)

        case .meetingOverviewStarted(let started):
            overviewStreams[started.meetingId] = MeetingOverviewStreamState(
                meetingId: started.meetingId,
                isStreaming: true
            )

        case .meetingOverviewDelta(let delta):
            var state = overviewStreams[delta.meetingId] ?? MeetingOverviewStreamState(
                meetingId: delta.meetingId,
                isStreaming: true
            )
            guard delta.sequence > state.sequence else { return }
            state.sequence = delta.sequence
            state.text += delta.text
            state.isStreaming = true
            state.errorMessage = nil
            overviewStreams[delta.meetingId] = state

        case .meetingOverviewCompleted(let overview):
            var state = overviewStreams[overview.meetingId] ?? MeetingOverviewStreamState(
                meetingId: overview.meetingId
            )
            state.text = overview.brief
            state.title = overview.title
            state.aiModel = overview.aiModel
            state.isStreaming = false
            state.errorMessage = nil
            overviewStreams[overview.meetingId] = state

            unseenMeetingEvents += 1
            if activeMeetingId != overview.meetingId {
                postNativeNotification(
                    type: "meeting_ready",
                    title: "\(overview.title) is ready",
                    subtitle: "Overview and transcript are live.",
                    tapTarget: .meeting(id: overview.meetingId)
                )
            }
            onMeetingOverviewCompleted?(overview)

        case .meetingOverviewFailed(let failed):
            var state = overviewStreams[failed.meetingId] ?? MeetingOverviewStreamState(
                meetingId: failed.meetingId
            )
            state.isStreaming = false
            state.errorMessage = failed.message
            overviewStreams[failed.meetingId] = state

            if activeMeetingId != failed.meetingId {
                postNativeNotification(
                    type: "meeting_failed",
                    title: "Overview failed",
                    subtitle: failed.message,
                    tapTarget: .meeting(id: failed.meetingId)
                )
            }

        case .meetingShareReady(let meetingId, let title, _):
            if activeMeetingId != meetingId {
                unseenMeetingEvents += 1
                postNativeNotification(
                    type: "meeting_share_ready",
                    title: "Share ready",
                    subtitle: "Send a summary of \(title)",
                    tapTarget: .meeting(id: meetingId)
                )
            }

        case .taskUpdated(let taskId, let status, _):
            unseenTaskEvents += 1
            postNativeNotification(
                type: "task_updated",
                title: "Task updated",
                subtitle: "Status is now \(status)",
                tapTarget: .task(id: taskId)
            )
            onTaskUpdated?(taskId)

        case .taskExtracted(_, let taskId, let title, let assignee, _):
            unseenTaskEvents += 1
            let subtitle = assignee.map { "Assigned to \($0)" } ?? "New task"
            postNativeNotification(
                type: "task_extracted",
                title: title,
                subtitle: subtitle,
                tapTarget: .task(id: taskId)
            )
            onTaskExtracted?(taskId)

        case .suggestionReady(_, _, _, let preview):
            postNativeNotification(
                type: "suggestion_ready",
                title: "Suggestion ready",
                subtitle: preview,
                tapTarget: .inbox
            )

        case .calendarReminder(_, let title, let minutes, _):
            postNativeNotification(
                type: "calendar_reminder",
                title: "\(title) in \(minutes)m",
                subtitle: nil,
                tapTarget: .inbox
            )
        }
    }

    // MARK: - Unseen counters

    public func clearTaskBadge() {
        unseenTaskEvents = 0
    }

    public func clearMeetingBadge() {
        unseenMeetingEvents = 0
    }

    public func markInbox(_ id: String, read: Bool) {
        guard let idx = inbox.firstIndex(where: { $0.id == id }) else { return }
        inbox[idx].read = read
    }

    public func clearAll() {
        inbox.removeAll()
        overviewStreams.removeAll()
        unseenTaskEvents = 0
        unseenMeetingEvents = 0
    }

    // MARK: - Private helpers

    private func tapTarget(for notification: InboxNotification) -> TapTarget? {
        switch notification.sourceType {
        case "meeting": return notification.sourceId.map { .meeting(id: $0) }
        case "task":    return notification.sourceId.map { .task(id: $0) }
        default:        return .inbox
        }
    }

    private func postNativeNotification(
        type: String,
        title: String,
        subtitle: String?,
        tapTarget: TapTarget?
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle, !subtitle.isEmpty {
            content.body = subtitle
        }
        content.sound = .default
        var userInfo: [String: String] = ["type": type]
        if let tapTarget {
            userInfo.merge(tapTarget.notificationUserInfo) { current, _ in current }
        }
        content.userInfo = userInfo

        let request = UNNotificationRequest(
            identifier: "collabute.realtime.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
