import Foundation
import Networking

/// Native notification tap destinations used by push and realtime-generated local notifications.
public enum TapTarget: Sendable, Equatable {
    case meeting(id: String)
    case task(id: String)
    case inbox
    /// Home, where Today lists the meeting with Join and Record.
    case home
    /// Foreground only: don't switch tabs or open any sheet (e.g. background
    /// recording alerts where the recorder is already on screen).
    case none
    case url(URL)
    /// "Record" on a meeting-starting notification.
    case recordEvent(id: String, title: String, start: Date, end: Date, meetingUrl: String?)

    var notificationUserInfo: [String: String] {
        switch self {
        case .meeting(let id): return ["meetingId": id]
        case .task(let id): return ["taskId": id]
        case .inbox: return ["target": "inbox"]
        case .home: return ["target": "home"]
        case .none: return ["target": "none"]
        case .url(let url): return ["url": url.absoluteString]
        case .recordEvent(let id, _, _, _, _): return ["recordEventId": id]
        }
    }

    /// The meeting reminder's Record button.
    public static let recordAction = "RECORD"

    /// Where a notification's payload leads. Anything in it is untrusted (a
    /// push can be crafted by whoever holds the APNs key, a local one by a
    /// bug): ids must be valid path segments and links must be plain https,
    /// otherwise the tap just opens the inbox.
    ///
    /// Only the reminder's Record button (`action`) records; a plain tap on
    /// the reminder opens Home, where the meeting shows with Join and Record.
    public static func from(userInfo: [AnyHashable: Any], action: String? = nil) -> TapTarget {
        if let eventId = validId(userInfo["recordEventId"]) {
            guard action == recordAction else { return .home }
            let start = (userInfo["recordEventStart"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
            let end = (userInfo["recordEventEnd"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? start.addingTimeInterval(3600)
            let title = (userInfo["recordEventTitle"] as? String).map { String($0.prefix(200)) }
            return .recordEvent(
                id: eventId,
                title: title.flatMap { $0.isEmpty ? nil : $0 } ?? "Meeting",
                start: start,
                end: max(end, start),
                meetingUrl: safeURL(userInfo["recordEventUrl"])?.absoluteString
            )
        }
        if let meetingId = validId(userInfo["meetingId"]) { return .meeting(id: meetingId) }
        if let taskId = validId(userInfo["taskId"]) { return .task(id: taskId) }
        if let url = safeURL(userInfo["url"]) { return .url(url) }
        if userInfo["target"] as? String == "home" { return .home }
        if let target = userInfo["target"] as? String, target == "none" || target == "recording" { return .none }
        return .inbox
    }

    /// An id that is safe to put in an API path, or nil.
    public static func validId(_ value: Any?) -> String? {
        guard let id = value as? String, (try? validatePathId(id)) != nil else { return nil }
        return id
    }

    /// An absolute https link without credentials, or nil. Custom schemes
    /// (including this app's own) and `javascript:`/`file:` never pass.
    public static func safeURL(_ value: Any?) -> URL? {
        guard let raw = value as? String, raw.count <= 2048,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
