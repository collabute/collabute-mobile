import Foundation
import Networking
import Observation
import os
import Realtime
import UserNotifications

private let upcomingLog = Logger(subsystem: "com.collabute.mobile", category: "calendar")

/// Today's meetings for Home, and a "starting now" notification with a
/// Record button for each. A phone can't capture another app's meeting audio
/// like desktop's auto-capture, so this is how a meeting gets recorded on iOS.
@MainActor
@Observable
public final class UpcomingStore {
    public nonisolated static let notificationCategory = "COLLABUTE_MEETING_START"
    public nonisolated static let recordAction = TapTarget.recordAction
    nonisolated static let reminderPrefix = "meeting-start-"
    /// Minutes before the start that the reminder shows.
    nonisolated static let leadMinutes = 2
    /// iOS keeps at most 64 pending requests per app; leave room for others.
    nonisolated static let maxReminders = 40

    public private(set) var events: [CalendarEvent] = []
    public private(set) var isLoaded = false
    /// Set by the notification's Record action; the app shell opens the recorder.
    public var pendingRecordEvent: CalendarEvent?
    let api: MeetingsAPI

    public init(api: MeetingsAPI) {
        self.api = api
    }

    /// Events still to come or happening now, soonest first.
    public var upcoming: [CalendarEvent] {
        events.filter { $0.endTime > .now }.sorted { $0.startTime < $1.startTime }
    }

    private var lastLoad = Date.distantPast
    private var generation = 0

    public func load() async {
        // Sign-in and becoming active can both ask within a moment.
        guard Date.now.timeIntervalSince(lastLoad) > 20 else { return }
        lastLoad = .now
        let generation = generation
        var events: [CalendarEvent]
        do {
            events = try await api.upcomingEvents(hoursAhead: 24)
        } catch {
            lastLoad = .distantPast
            let reason = (error as? APIError)?.diagnosticMessage ?? String(describing: type(of: error))
            upcomingLog.error("calendar events failed: \(reason, privacy: .private)")
            return
        }
        guard generation == self.generation else { return }
        #if DEBUG
        // CB_DEV_SAMPLE_EVENT=1 adds a meeting starting in 3 minutes (simulator checks).
        if ProcessInfo.processInfo.environment["CB_DEV_SAMPLE_EVENT"] == "1" {
            events.append(CalendarEvent(
                id: "dev-sample", title: "Design review", startTime: .now.addingTimeInterval(180),
                endTime: .now.addingTimeInterval(1980), meetingUrl: "https://meet.google.com/abc-defg-hij",
                attendees: ["a@x.com", "b@x.com", "c@x.com"]
            ))
        }
        #endif
        upcomingLog.info("calendar events: \(events.count, privacy: .public) in the next 24h")
        self.events = events
        isLoaded = true
        await scheduleReminders()
    }

    /// Sign-out: forget the calendar and cancel every reminder it set, so
    /// the next account on this phone doesn't get them.
    public func reset() {
        generation += 1
        events = []
        isLoaded = false
        pendingRecordEvent = nil
        lastLoad = .distantPast
        Task { await Self.cancelReminders() }
    }

    public func dismiss(_ event: CalendarEvent) async {
        events.removeAll { $0.id == event.id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminderPrefix + event.id])
        try? await api.dismissEvent(id: event.id)
    }

    public func event(id: String) -> CalendarEvent? { events.first { $0.id == id } }

    /// Registers the "Record" action. Call once at launch.
    public nonisolated static func registerNotificationCategory() {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let record = UNNotificationAction(identifier: recordAction, title: "Record", options: [.foreground])
            let category = UNNotificationCategory(identifier: notificationCategory, actions: [record], intentIdentifiers: [])
            var all = await center.notificationCategories().filter { $0.identifier != notificationCategory }
            all.insert(category)
            center.setNotificationCategories(all)
        }
    }

    /// Removes every pending and delivered meeting reminder.
    public nonisolated static func cancelReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(reminderPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let delivered = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(reminderPrefix) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }

    struct PlannedReminder: Equatable {
        let id: String
        let event: CalendarEvent
        let fireDate: Date
    }

    /// One reminder per meeting, `leadMinutes` before it starts, for meetings
    /// that haven't reached that point yet. The same meeting on two calendars
    /// (same title and start) reminds once.
    nonisolated static func plan(_ events: [CalendarEvent], now: Date) -> [PlannedReminder] {
        var seenIds = Set<String>()
        var seenSlots = Set<String>()
        var out: [PlannedReminder] = []
        for event in events.sorted(by: { $0.startTime < $1.startTime }) {
            guard !event.isDismissed else { continue }
            let fireDate = event.startTime.addingTimeInterval(TimeInterval(-leadMinutes * 60))
            guard fireDate > now else { continue }
            let slot = "\(event.title.lowercased())|\(Int(event.startTime.timeIntervalSince1970))"
            guard seenIds.insert(event.id).inserted, seenSlots.insert(slot).inserted else { continue }
            out.append(PlannedReminder(id: reminderPrefix + event.id, event: event, fireDate: fireDate))
            if out.count == maxReminders { break }
        }
        return out
    }

    private func scheduleReminders() async {
        let center = UNUserNotificationCenter.current()
        await Self.cancelPendingReminders(center)
        // Settings › Notifications › Meeting reminders (same key as SettingsPrefs).
        guard UserDefaults.standard.object(forKey: "notifUpcoming") as? Bool ?? true else { return }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral else {
            upcomingLog.info("reminders skipped: notifications not allowed")
            return
        }

        let now = Date()
        let planned = Self.plan(upcoming, now: now)
        var scheduled = 0
        for reminder in planned {
            let event = reminder.event
            let content = UNMutableNotificationContent()
            content.title = event.title.isEmpty ? "Meeting starting" : event.title
            content.body = "Starts in \(Self.leadMinutes) minutes. Tap Record to capture it with Collabute."
            content.sound = .default
            content.categoryIdentifier = Self.notificationCategory
            content.threadIdentifier = "meeting-reminders"
            content.userInfo = [
                "type": "meeting_upcoming",
                "recordEventId": event.id,
                "recordEventTitle": event.title,
                "recordEventStart": event.startTime.timeIntervalSince1970,
                "recordEventEnd": event.endTime.timeIntervalSince1970,
                "recordEventUrl": event.joinURL?.absoluteString ?? "",
            ]
            // An interval, not calendar components: the reminder fires at the
            // same instant whatever the phone's time zone does before then.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.fireDate.timeIntervalSince(now)), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
                scheduled += 1
            } catch {
                upcomingLog.error("reminder not scheduled: \(error.localizedDescription, privacy: .private)")
            }
        }
        upcomingLog.info("reminders scheduled: \(scheduled, privacy: .public)")
    }

    private nonisolated static func cancelPendingReminders(_ center: UNUserNotificationCenter) async {
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(reminderPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
    }
}
