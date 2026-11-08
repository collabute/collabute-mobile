import Foundation

/// Native notification tap destinations used by push and realtime-generated local notifications.
public enum TapTarget: Sendable, Equatable {
    case meeting(id: String)
    case task(id: String)
    case inbox
    case url(URL)
    /// "Record" on a meeting-starting notification.
    case recordEvent(id: String, title: String, start: Date, end: Date, meetingUrl: String?)

    var notificationUserInfo: [String: String] {
        switch self {
        case .meeting(let id): return ["meetingId": id]
        case .task(let id): return ["taskId": id]
        case .inbox: return ["target": "inbox"]
        case .url(let url): return ["url": url.absoluteString]
        case .recordEvent(let id, _, _, _, _): return ["recordEventId": id]
        }
    }
}
