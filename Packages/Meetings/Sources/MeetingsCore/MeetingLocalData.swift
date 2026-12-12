import Foundation
import os

/// Things the phone keeps for one signed-in account: your meeting notes and
/// which meeting a calendar event became. Keys carry the account so another
/// account on this device never reads them.
public enum MeetingLocalData {
    private static let owner = OSAllocatedUnfairLock<String?>(initialState: nil)

    public static var currentOwner: String? { owner.withLock { $0 } }

    public static func setOwner(_ value: String?) {
        owner.withLock { $0 = value }
    }

    public static func notesKey(meetingId: String, owner: String) -> String {
        "meeting.notes.\(owner).\(meetingId)"
    }

    public static func calendarMeetingKey(eventId: String, owner: String) -> String {
        "calendar.meeting.\(owner).\(eventId)"
    }

    /// Notes for the meeting, adopting a note saved before notes were kept
    /// per account (one account per device until now).
    public static func notes(meetingId: String, owner: String?, defaults: UserDefaults = .standard) -> String {
        guard let owner else { return "" }
        let key = notesKey(meetingId: meetingId, owner: owner)
        if let value = defaults.string(forKey: key) { return value }
        let legacyKey = "meeting.notes.\(meetingId)"
        guard let legacy = defaults.string(forKey: legacyKey) else { return "" }
        defaults.set(legacy, forKey: key)
        defaults.removeObject(forKey: legacyKey)
        return legacy
    }

    public static func setNotes(_ value: String, meetingId: String, owner: String?, defaults: UserDefaults = .standard) {
        guard let owner else { return }
        let key = notesKey(meetingId: meetingId, owner: owner)
        if value.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value, forKey: key)
        }
    }
}
