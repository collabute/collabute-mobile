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

    public init(id: String, title: String, startTime: Date, endTime: Date, meetingUrl: String?, attendees: [String] = [], prep: MeetingPrepFlag? = nil) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.meetingUrl = meetingUrl
        self.attendees = attendees
        self.prep = prep
    }

    public var isHappeningNow: Bool { startTime <= .now && endTime > .now }
    public var joinURL: URL? { meetingUrl.flatMap(URL.init(string:)) }
}

struct CalendarEventsResponse: Decodable, Sendable {
    let events: [CalendarEvent]
}

extension MeetingsAPI {
    public func upcomingEvents(hoursAhead: Int = 24) async throws -> [CalendarEvent] {
        let response: CalendarEventsResponse = try await client.get("/api/calendar/events?hoursAhead=\(hoursAhead)")
        return response.events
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
    /// like desktop's ensureMeetingFromCalendarEvent) and then started.
    func startMeeting(for event: CalendarEvent) async throws -> String {
        let key = "calendar.meeting.\(event.id)"
        var meetingId = UserDefaults.standard.string(forKey: key)
        if meetingId == nil {
            let created: IdOnly = try await client.post("/api/meetings", body: CreateBody(
                title: event.title.isEmpty ? "Untitled Meeting" : event.title,
                source: Self.source(for: event.meetingUrl),
                scheduledStart: event.startTime,
                scheduledEnd: event.endTime,
                externalId: event.id,
                meetingUrl: event.meetingUrl
            ))
            meetingId = created.id
            UserDefaults.standard.set(created.id, forKey: key)
        }
        guard let meetingId else { throw APIError.invalidParameter("meetingId") }
        try validatePathId(meetingId, name: "meetingId")
        _ = try await client.post("/api/meetings/\(meetingId)/start", body: Empty(), as: IdOnly.self)
        return meetingId
    }

    static func source(for url: String?) -> String {
        guard let url = url?.lowercased() else { return "MANUAL" }
        if url.contains("meet.google.com") { return "GOOGLE_MEET" }
        if url.contains("zoom.us") { return "ZOOM" }
        return "MANUAL"
    }
}
