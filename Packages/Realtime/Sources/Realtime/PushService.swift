import Foundation
import UIKit
import UserNotifications
import Networking
import Observation

/// A snapshot of the user's notification preferences. `PushService` queries a
/// provider closure every time a push arrives, so toggling a switch in
/// Settings takes effect on the very next notification without restarting
/// the push pipeline.
public struct NotificationPrefs: Sendable {
    public var upcoming: Bool
    public var autojoin: Bool
    public var summary: Bool
    public var mention: Bool
    public var assigned: Bool
    public var due: Bool
    public var quietEnabled: Bool
    public var quietStartMinutes: Int
    public var quietEndMinutes: Int

    public init(
        upcoming: Bool = true, autojoin: Bool = true, summary: Bool = true,
        mention: Bool = true, assigned: Bool = true, due: Bool = false,
        quietEnabled: Bool = true,
        quietStartMinutes: Int = 22 * 60,
        quietEndMinutes: Int = 7 * 60
    ) {
        self.upcoming = upcoming; self.autojoin = autojoin; self.summary = summary
        self.mention = mention; self.assigned = assigned; self.due = due
        self.quietEnabled = quietEnabled
        self.quietStartMinutes = quietStartMinutes
        self.quietEndMinutes = quietEndMinutes
    }

    /// True if a push with this `type` should be suppressed based on the
    /// user's toggles. Unknown types pass through (better false-positive than
    /// silently dropping backend-added categories).
    public func isMuted(type: String?) -> Bool {
        guard let type else { return false }
        switch type {
        case "meeting_upcoming":                return !upcoming
        case "meeting_autojoin":                return !autojoin
        case "meeting_ready", "meeting_summary": return !summary
        case "mention":                         return !mention
        case "task_assigned":                   return !assigned
        case "task_due":                        return !due
        default:                                return false
        }
    }

    /// True if `now` falls in the user's quiet-hours window. Handles windows
    /// that wrap past midnight (e.g. 22:00 → 07:00).
    public func isQuietHour(_ now: Date = Date()) -> Bool {
        guard quietEnabled else { return false }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if quietStartMinutes <= quietEndMinutes {
            return nowMin >= quietStartMinutes && nowMin < quietEndMinutes
        } else {
            return nowMin >= quietStartMinutes || nowMin < quietEndMinutes
        }
    }

    /// Quiet hours silence most types, but `mention` is kept loud because
    /// it's the highest-urgency direct-to-user signal.
    public func isQuietHourSuppressed(type: String?) -> Bool {
        guard isQuietHour() else { return false }
        // A meeting on your own calendar about to start still shows.
        return type != "mention" && type != "meeting_upcoming"
    }
}

/// Registers the device with APNs + posts the resulting token to the gateway
/// `/api/users/me/push-tokens` endpoint. Also implements
/// `UNUserNotificationCenterDelegate` so foreground notifications use native
/// iOS presentation and taps deep-link into the right screen.
@Observable
@MainActor
public final class PushService: NSObject, UNUserNotificationCenterDelegate {

    public private(set) var registered = false
    public private(set) var lastError: String?
    public private(set) var deviceToken: String?

    private let apiClient: APIClient
    private weak var center: CBNotificationCenter?
    private let prefsProvider: @MainActor () -> NotificationPrefs

    /// Persisted across launches so a sign-out that follows a relaunch can
    /// still tell the server to drop push delivery for this device.
    private static let deviceTokenDefaultsKey = "com.collabute.mobile.push.deviceToken"

    public init(
        apiClient: APIClient,
        center: CBNotificationCenter,
        prefsProvider: @escaping @MainActor () -> NotificationPrefs = { @MainActor in NotificationPrefs() }
    ) {
        self.apiClient = apiClient
        self.center = center
        self.prefsProvider = prefsProvider
        super.init()
        UNUserNotificationCenter.current().delegate = self
        self.deviceToken = UserDefaults.standard.string(forKey: Self.deviceTokenDefaultsKey)
    }

    // MARK: - Permission + registration

    /// Requests notification permission and registers for APNs. Safe to call
    /// repeatedly — iOS dedupes, and the backend upserts by token.
    /// Skips APNs registration on Simulator (no push token available).
    public func requestAndRegister() async {
        let granted: Bool
        do {
            granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            lastError = UserFacingError.message(for: error)
            return
        }
        guard granted else {
            lastError = "Notification permission denied"
            return
        }
        #if targetEnvironment(simulator)
        // Simulator cannot receive APNs tokens; native local notifications still work.
        registered = true
        lastError = nil
        #else
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// Called from the app's AppDelegate when APNs returns a token.
    public func didRegister(deviceToken: Data) async {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        self.deviceToken = hex
        UserDefaults.standard.set(hex, forKey: Self.deviceTokenDefaultsKey)
        do {
            try await sendToServer(token: hex)
            registered = true
            lastError = nil
        } catch {
            lastError = UserFacingError.message(for: error)
        }
    }

    public func didFailToRegister(error: Error) {
        lastError = UserFacingError.message(for: error)
    }

    public func unregister() async throws {
        // Fall back to the persisted token if in-memory is nil (first session
        // after sign-in relaunch) — otherwise we'd leave push active for a
        // signed-out device.
        let hex = deviceToken ?? UserDefaults.standard.string(forKey: Self.deviceTokenDefaultsKey)
        guard let hex else { return }
        try validatePathId(hex, name: "push token")
        _ = try await apiClient.delete("/api/users/me/push-tokens/\(hex)", as: EmptyResponse.self)
        registered = false
        deviceToken = nil
        UserDefaults.standard.removeObject(forKey: Self.deviceTokenDefaultsKey)
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Called when a push or realtime-generated local notification arrives
    /// while the app is in the foreground. If the user has muted this type
    /// or we're in quiet hours, suppress entirely.
    public nonisolated func userNotificationCenter(
        _ notificationCenter: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        let payload = SendablePayload(userInfo: content.userInfo)
        await MainActor.run { [weak self, payload] in
            guard let self else { return }
            let prefs = self.prefsProvider()
            if prefs.isMuted(type: payload.type) || prefs.isQuietHourSuppressed(type: payload.type) {
                return
            }
        }
        let prefs = await MainActor.run { [weak self] in self?.prefsProvider() ?? NotificationPrefs() }
        if prefs.isMuted(type: payload.type) || prefs.isQuietHourSuppressed(type: payload.type) {
            return []
        }
        return [.banner, .list, .sound]
    }

    /// Called when the user taps a push notification (from banner or Lock Screen).
    /// We honor the prefs here too — if a user taps a notification that
    /// happens to be muted (unlikely since iOS wouldn't show the banner for
    /// it, but possible via notification center replay), still navigate.
    public nonisolated func userNotificationCenter(
        _ notificationCenter: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let payload = SendablePayload(
            userInfo: response.notification.request.content.userInfo,
            actionIdentifier: response.actionIdentifier
        )
        await MainActor.run { [weak self, payload] in
            guard let self, let center = self.center,
                  let target = payload.tapTarget else { return }
            center.onNavigate?(target)
        }
    }

    // MARK: - Private helpers

    private struct RegisterBody: Codable, Sendable {
        let token: String
        let platform: String
        let bundleId: String
        let appVersion: String
    }

    private struct EmptyResponse: Codable, Sendable {}

    private func sendToServer(token: String) async throws {
        let body = RegisterBody(
            token: token,
            platform: "ios",
            bundleId: Bundle.main.bundleIdentifier ?? "com.collabute.mobile",
            appVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
        )
        _ = try await apiClient.post("/api/users/me/push-tokens", body: body, as: EmptyResponse.self)
    }

    /// Sendable view of the relevant primitive fields we need from
    /// `UNNotificationContent.userInfo` (an `NSDictionary`, not `Sendable`).
    private struct SendablePayload: Sendable {
        let type: String?
        let tapTarget: TapTarget?

        init(userInfo: [AnyHashable: Any], actionIdentifier: String? = nil) {
            self.type = userInfo["type"] as? String
            if let eventId = userInfo["recordEventId"] as? String {
                // A meeting-starting reminder: "Record", or a tap on it, records the event.
                let start = (userInfo["recordEventStart"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
                let end = (userInfo["recordEventEnd"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? start.addingTimeInterval(3600)
                let url = (userInfo["recordEventUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                self.tapTarget = .recordEvent(
                    id: eventId,
                    title: userInfo["recordEventTitle"] as? String ?? "Meeting",
                    start: start, end: end, meetingUrl: url
                )
                _ = actionIdentifier
            } else if let meetingId = userInfo["meetingId"] as? String {
                self.tapTarget = .meeting(id: meetingId)
            } else if let taskId = userInfo["taskId"] as? String {
                self.tapTarget = .task(id: taskId)
            } else if let urlStr = userInfo["url"] as? String,
                      let url = URL(string: urlStr),
                      Self.isSafePushURL(url) {
                self.tapTarget = .url(url)
            } else {
                self.tapTarget = .inbox
            }
        }

        /// Allow-list push-payload URLs to prevent a crafted push from opening
        /// `javascript:`, `file:`, or other-app schemes via the tap handler.
        private static func isSafePushURL(_ url: URL) -> Bool {
            switch url.scheme?.lowercased() {
            case "https", "collabute-mobile": return true
            default: return false
            }
        }
    }

}
