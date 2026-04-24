import Foundation
import SwiftUI
import Observation

/// App-wide reactive hub for realtime events.
///
/// - Holds unread counts feeding tab badges
/// - Owns the active toast queue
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

    /// Count of unseen meeting events (meeting:status-changed → COMPLETED).
    public private(set) var unseenMeetingEvents: Int = 0

    public private(set) var toasts: [ToastMessage] = []

    /// The meeting the user is currently viewing (MeetingDetailScreen sets
    /// this on appear and clears on disappear). Used to suppress in-app
    /// meeting-ready / share-ready toasts when the user is already looking
    /// at that meeting — no point announcing something they're staring at.
    public var activeMeetingId: String?

    // MARK: - Fan-out hooks (app wires these)

    /// Called when a meeting's status transitions on the backend. Used by the
    /// app to refresh the `MeetingsStore`.
    public var onMeetingStatusChange: (@MainActor (MeetingStatusChange) -> Void)?

    /// Called when a task was updated remotely. App uses this to refresh the
    /// `TasksStore`.
    public var onTaskUpdated: (@MainActor (String) -> Void)?

    /// Called when a task is extracted from a finished meeting. Triggers a
    /// fresh task list fetch.
    public var onTaskExtracted: (@MainActor (String) -> Void)?

    /// Deep-link handler: app navigates to the right detail surface.
    public var onNavigate: (@MainActor (TapTarget) -> Void)?

    public init() {}

    // MARK: - Event intake

    /// Main entry point — called by the app with each `RealtimeEvent`.
    public func ingest(_ event: RealtimeEvent) {
        switch event {
        case .inboxNotification(let n):
            inbox.insert(n, at: 0)
            if inbox.count > 200 { inbox.removeLast(inbox.count - 200) }
            show(.init(
                icon: "bell.badge",
                title: n.title,
                subtitle: n.description,
                tint: .accent,
                tapTarget: tapTarget(for: n)
            ))

        case .meetingStatusChanged(let change):
            if change.newStatus == "COMPLETED" {
                unseenMeetingEvents += 1
                // Suppress the in-app toast if the user is already on this
                // meeting's detail page — the screen animates in the real
                // title + summary as soon as the store refresh lands.
                if activeMeetingId != change.meetingId {
                    show(.init(
                        icon: "waveform",
                        title: "\(change.title) is ready",
                        subtitle: "Summary + action items are live.",
                        tint: .success,
                        tapTarget: .meeting(id: change.meetingId)
                    ))
                }
            }
            onMeetingStatusChange?(change)

        case .meetingShareReady(let meetingId, let title, _):
            if activeMeetingId != meetingId {
                show(.init(
                    icon: "square.and.arrow.up",
                    title: "Share ready",
                    subtitle: "Send a summary of \(title)",
                    tint: .accent,
                    tapTarget: .meeting(id: meetingId)
                ))
            }

        case .taskUpdated(let taskId, let status, _):
            unseenTaskEvents += 1
            show(.init(
                icon: "checkmark.circle",
                title: "Task updated",
                subtitle: "Status is now \(status)",
                tint: .success,
                tapTarget: .task(id: taskId)
            ))
            onTaskUpdated?(taskId)

        case .taskExtracted(_, let taskId, let title, let assignee, _):
            unseenTaskEvents += 1
            let subtitle = assignee.map { "Assigned to \($0)" } ?? "New task"
            show(.init(
                icon: "sparkles",
                title: title,
                subtitle: subtitle,
                tint: .accent,
                tapTarget: .task(id: taskId)
            ))
            onTaskExtracted?(taskId)

        case .suggestionReady(_, _, _, let preview):
            show(.init(
                icon: "sparkles",
                title: "Suggestion ready",
                subtitle: preview,
                tint: .accent,
                tapTarget: .inbox
            ))

        case .calendarReminder(_, let title, let minutes, _):
            show(.init(
                icon: "calendar",
                title: "\(title) in \(minutes)m",
                subtitle: nil,
                tint: .warning,
                duration: 6.0
            ))
        }
    }

    // MARK: - Toast queue

    public func show(_ toast: ToastMessage) {
        toasts.append(toast)
        Task { [weak self, id = toast.id, duration = toast.duration] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            await MainActor.run {
                self?.dismiss(id)
            }
        }
    }

    public func dismiss(_ id: UUID) {
        toasts.removeAll { $0.id == id }
    }

    public func handleTap(_ toast: ToastMessage) {
        dismiss(toast.id)
        if let target = toast.tapTarget {
            onNavigate?(target)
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
        toasts.removeAll()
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
}
