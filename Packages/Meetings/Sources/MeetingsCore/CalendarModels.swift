import Foundation
import Networking

/// A calendar event from `GET /api/calendar/events` (desktop `CalendarEvent`).
public struct CalendarEvent: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let startTime: Date
    public let endTime: Date
    public let meetingUrl: String?
    public let attendees: [String]
    public let prep: MeetingPrepFlag?
    public let isDismissed: Bool

    public init(id: String, title: String, startTime: Date, endTime: Date, meetingUrl: String?, attendees: [String] = [], prep: MeetingPrepFlag? = nil, isDismissed: Bool = false) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.meetingUrl = meetingUrl
        self.attendees = attendees
        self.prep = prep
        self.isDismissed = isDismissed
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, startTime, endTime, meetingUrl, attendees, prep, isDismissed
    }

    /// The service sends `attendees` and `title` as null for some events
    /// (calendar.types.ts); one such event must not fail the whole list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        startTime = try c.decode(Date.self, forKey: .startTime)
        endTime = try c.decodeIfPresent(Date.self, forKey: .endTime) ?? startTime
        meetingUrl = try c.decodeIfPresent(String.self, forKey: .meetingUrl)
        attendees = try c.decodeIfPresent([String].self, forKey: .attendees) ?? []
        prep = try? c.decodeIfPresent(MeetingPrepFlag.self, forKey: .prep)
        isDismissed = try c.decodeIfPresent(Bool.self, forKey: .isDismissed) ?? false
    }

    public func isHappening(at now: Date) -> Bool { startTime <= now && endTime > now }
    /// Only web links; a calendar can hold any text in this field.
    public var joinURL: URL? {
        guard let url = meetingUrl.flatMap(URL.init(string:)), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }
}

struct CalendarEventsResponse: Decodable, Sendable {
    let events: [CalendarEvent]
}

extension MeetingsAPI {
    public func upcomingEvents(hoursAhead: Int = 24) async throws -> [CalendarEvent] {
        let hours = min(max(hoursAhead, 1), 168)
        let response: CalendarEventsResponse = try await client.get("/api/calendar/events?" + Self.query([("hoursAhead", String(hours))]))
        return response.events.filter { !$0.isDismissed }
    }

    private struct Empty: Codable, Sendable {}

    public func dismissEvent(id: String) async throws {
        try validatePathId(id, name: "eventId")
        _ = try await client.post("/api/calendar/events/\(id)/dismiss", body: Empty(), as: Empty.self)
    }

    private struct CreateBody: Encodable, Sendable {
        let title: String
        let source: String
        let scheduledStart: Date
        let scheduledEnd: Date
        let externalId: String
        let meetingUrl: String?
    }

    private struct IdOnly: Decodable, Sendable { let id: String }

    /// The meeting for a calendar event, created once (linked by `externalId`,
    /// like desktop's ensureMeetingFromCalendarEvent) and then started. The
    /// link is kept per account; a link to a meeting that is gone is dropped
    /// and a new meeting is made.
    public func startMeeting(for event: CalendarEvent) async throws -> String {
        let key = MeetingLocalData.currentOwner.map { MeetingLocalData.calendarMeetingKey(eventId: event.id, owner: $0) }
        if let key, let saved = UserDefaults.standard.string(forKey: key) {
            do {
                try await start(meetingId: saved)
                return saved
            } catch let error as APIError where error.isNotFound {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let created: IdOnly = try await client.post("/api/meetings", body: CreateBody(
            title: event.title.isEmpty ? "Untitled Meeting" : event.title,
            source: Self.source(for: event.meetingUrl),
            scheduledStart: event.startTime,
            scheduledEnd: event.endTime,
            externalId: event.id,
            meetingUrl: event.joinURL?.absoluteString
        ))
        if let key { UserDefaults.standard.set(created.id, forKey: key) }
        try await start(meetingId: created.id)
        return created.id
    }

    private func start(meetingId: String) async throws {
        try validatePathId(meetingId, name: "meetingId")
        _ = try await client.post("/api/meetings/\(meetingId)/start", body: Empty(), as: IdOnly.self)
    }

    static func source(for url: String?) -> String {
        guard let url = url?.lowercased() else { return "MANUAL" }
        if url.contains("meet.google.com") { return "GOOGLE_MEET" }
        if url.contains("zoom.us") { return "ZOOM" }
        return "MANUAL"
    }
}
