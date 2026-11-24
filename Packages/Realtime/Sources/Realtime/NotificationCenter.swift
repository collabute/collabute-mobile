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
    /// Brief deltas not yet published. A fast stream then redraws the meeting
    /// screen (and re-parses its Markdown) a dozen times a second, not per token.
    @ObservationIgnored private var pendingOverviews: [String: MeetingOverviewStreamState] = [:]
    @ObservationIgnored private var overviewFlush: Task<Void, Never>?
    static let overviewFlushInterval = Duration.milliseconds(80)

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

    /// Deep-link handler: app navigates to the right detail surface. A tap
    /// that arrived before this was set (a cold launch from a notification)
    /// is delivered as soon as it is.
    @ObservationIgnored public var onNavigate: (@MainActor (TapTarget) -> Void)? {
        didSet {
            guard let onNavigate, let pending = pendingNavigation else { return }
            pendingNavigation = nil
            onNavigate(pending)
        }
    }
    @ObservationIgnored private var pendingNavigation: TapTarget?
    /// A live inbox item, for the Inbox screen's store.
    public var onInboxNotification: (@MainActor (InboxNotification) -> Void)?

    public init() {}

    /// Routes a notification tap, holding it until the app has wired `onNavigate`.
    public func navigate(to target: TapTarget) {
        if let onNavigate {
            onNavigate(target)
        } else {
            pendingNavigation = target
        }
    }

    // MARK: - Event intake

    /// Main entry point — called by the app with each `RealtimeEvent`.
    public func ingest(_ event: RealtimeEvent) {
        switch event {
        case .inboxNotification(let n):
            onInboxNotification?(n)
            inbox.insert(n, at: 0)
            if inbox.count > 200 { inbox.removeLast(inbox.count - 200) }
            // The gateway also pushes every inbox item over APNs; whichever
            // lands second is dropped (see PushService.willPresent).
            postNativeNotification(
                type: "inbox",
                title: n.title,
                subtitle: n.description,
                tapTarget: Self.tapTarget(for: n),
                notificationId: n.id
            )

        case .meetingStatusChanged(let change):
            onMeetingStatusChange?(change)

        case .meetingOverviewStarted(let started):
            pendingOverviews[started.meetingId] = nil
            overviewStreams[started.meetingId] = MeetingOverviewStreamState(
                meetingId: started.meetingId,
                isStreaming: true
            )

        case .meetingOverviewDelta(let delta):
            var state = pendingOverviews[delta.meetingId] ?? overviewStreams[delta.meetingId] ?? MeetingOverviewStreamState(
                meetingId: delta.meetingId,
                isStreaming: true
            )
            guard delta.sequence > state.sequence else { return }
            state.sequence = delta.sequence
            state.text += delta.text
            state.isStreaming = true
            state.errorMessage = nil
            pendingOverviews[delta.meetingId] = state
            guard overviewFlush == nil else { return }
            overviewFlush = Task { [weak self] in
                try? await Task.sleep(for: Self.overviewFlushInterval)
                guard let self, !Task.isCancelled else { return }
                self.overviewFlush = nil
                self.overviewStreams.merge(self.pendingOverviews) { $1 }
                self.pendingOverviews = [:]
            }

        case .meetingOverviewCompleted(let overview):
            pendingOverviews[overview.meetingId] = nil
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
            var state = pendingOverviews.removeValue(forKey: failed.meetingId) ?? overviewStreams[failed.meetingId] ?? MeetingOverviewStreamState(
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

        case .taskUpdated(let taskId, _, _):
            // Broadcast to the whole organization for every task change: a
            // badge count, never a banner.
            unseenTaskEvents += 1
            onTaskUpdated?(taskId)

        case .taskExtracted(let meetingId, let taskId, let title, let assignee, _):
            unseenTaskEvents += 1
            let subtitle = assignee.map { "Assigned to \($0)" } ?? "New task"
            postNativeNotification(
                type: "task_extracted",
                title: title,
                subtitle: subtitle,
                tapTarget: TapTarget.validId(meetingId).map { .meeting(id: $0) }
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
        pendingOverviews.removeAll()
        overviewFlush?.cancel()
        overviewFlush = nil
        unseenTaskEvents = 0
        unseenMeetingEvents = 0
    }

    // MARK: - Private helpers

    /// The gateway sends `sourceType` upper-case (`MEETING`, `EXTERNAL_TASK`).
    static func tapTarget(for notification: InboxNotification) -> TapTarget {
        let id = TapTarget.validId(notification.sourceId)
        switch notification.sourceType?.uppercased() {
        case "MEETING": if let id { return .meeting(id: id) }
        case "EXTERNAL_TASK", "TASK": if let id { return .task(id: id) }
        default: break
        }
        return TapTarget.safeURL(notification.actionUrl).map { .url($0) } ?? .inbox
    }

    private func postNativeNotification(
        type: String,
        title: String,
        subtitle: String?,
        tapTarget: TapTarget?,
        notificationId: String? = nil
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
        if let notificationId { userInfo["notificationId"] = notificationId }
        content.userInfo = userInfo

        let request = UNNotificationRequest(
            identifier: notificationId.map { "inbox:\($0)" } ?? "collabute.realtime.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        let center = UNUserNotificationCenter.current()
        guard let notificationId else {
            center.add(request)
            return
        }
        Task {
            let delivered = await center.deliveredNotifications()
            let alreadyShown = delivered.contains {
                $0.request.content.userInfo["notificationId"] as? String == notificationId
            }
            if !alreadyShown { try? await center.add(request) }
        }
    }
}
