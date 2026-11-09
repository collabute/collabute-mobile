import Foundation
import Observation
import os
import UserNotifications

private let upcomingLog = Logger(subsystem: "com.collabute.mobile", category: "calendar")

/// Today's meetings for Home, and a "starting now" notification with a
/// Record button for each. A phone can't capture another app's meeting audio
/// like desktop's auto-capture, so this is how a meeting gets recorded on iOS.
@MainActor
@Observable
public final class UpcomingStore {
    public static let notificationCategory = "COLLABUTE_MEETING_START"
    public static let recordAction = "RECORD"
    private static let reminderPrefix = "meeting-start-"
    /// Minutes before the start that the reminder shows.
    private static let leadMinutes = 2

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

    public func load() async {
        // Sign-in and becoming active can both ask within a moment.
        guard Date.now.timeIntervalSince(lastLoad) > 20 else { return }
        lastLoad = .now
        var events: [CalendarEvent]
        do {
            events = try await api.upcomingEvents(hoursAhead: 24)
        } catch {
            upcomingLog.error("calendar events failed: \(String(describing: error).prefix(200), privacy: .public)")
            return
        }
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

    public func dismiss(_ event: CalendarEvent) async {
        events.removeAll { $0.id == event.id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminderPrefix + event.id])
        try? await api.dismissEvent(id: event.id)
    }

    public func event(id: String) -> CalendarEvent? { events.first { $0.id == id } }

    /// Registers the "Record" action. Call once at launch.
    public static func registerNotificationCategory() {
        let record = UNNotificationAction(identifier: recordAction, title: "Record", options: [.foreground])
        let category = UNNotificationCategory(identifier: notificationCategory, actions: [record], intentIdentifiers: [])
        UNUserNotificationCenter.current().getNotificationCategories { existing in
            var all = existing.filter { $0.identifier != notificationCategory }
            all.insert(category)
            UNUserNotificationCenter.current().setNotificationCategories(all)
        }
    }

    private func scheduleReminders() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        // Settings › Notifications › Meeting reminders (same key as SettingsPrefs).
        guard UserDefaults.standard.object(forKey: "notifUpcoming") as? Bool ?? true else { return }

        for event in upcoming {
            let fireDate = event.startTime.addingTimeInterval(TimeInterval(-Self.leadMinutes * 60))
            guard fireDate > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = event.title.isEmpty ? "Meeting starting" : event.title
            content.body = "Starts at \(event.startTime.formatted(date: .omitted, time: .shortened)). Record it with Collabute."
            content.sound = .default
            content.categoryIdentifier = Self.notificationCategory
            content.userInfo = [
                "type": "meeting_upcoming",
                "recordEventId": event.id,
                "recordEventTitle": event.title,
                "recordEventStart": event.startTime.timeIntervalSince1970,
                "recordEventEnd": event.endTime.timeIntervalSince1970,
                "recordEventUrl": event.meetingUrl ?? "",
            ]
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate),
                repeats: false
            )
            try? await center.add(UNNotificationRequest(identifier: Self.reminderPrefix + event.id, content: content, trigger: trigger))
            upcomingLog.info("reminder scheduled for an event at \(fireDate.formatted(date: .omitted, time: .standard), privacy: .public)")
        }
    }
}
