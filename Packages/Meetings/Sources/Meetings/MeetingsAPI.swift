import Foundation
import Networking

public struct MeetingsAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func list(page: Int = 1, limit: Int = 100, status: MeetingStatus? = nil) async throws -> [MeetingListItem] {
        var path = "/api/meetings?page=\(page)&limit=\(limit)"
        if let status { path += "&status=\(status.rawValue)" }
        let response: MeetingListResponse = try await client.get(path)
        return response.meetings
    }

    public func detail(id: String) async throws -> MeetingDetail {
        try validatePathId(id, name: "meetingId")
        return try await client.get("/api/meetings/\(id)")
    }

    public func transcript(id: String) async throws -> MeetingTranscriptResponse {
        try validatePathId(id, name: "meetingId")
        return try await client.get("/api/meetings/\(id)/transcript")
    }

    public struct QuickStartRequest: Codable, Sendable {
        public let title: String?
        public let source: String
        public init(title: String?, source: String = "MANUAL") {
            self.title = title; self.source = source
        }
    }

    public func quickStart(title: String?) async throws -> MeetingListItem {
        try await client.post("/api/meetings/quick-start", body: QuickStartRequest(title: title))
    }

    public struct EndMeetingResponse: Codable, Sendable {
        public let id: String
        public let status: String
        public let endedAt: String?
    }

    /// Body of POST /api/meetings/:id/end carrying the user's AI follow-up
    /// preferences so the backend knows whether to generate a summary,
    /// extract action items, and push tasks to external trackers. Backend
    /// ignores fields it doesn't understand, so this is forward-compatible.
    public struct EndMeetingBody: Codable, Sendable {
        public let autoSummary: Bool
        public let extractActions: Bool
        public let pushTasks: Bool
        public init(autoSummary: Bool = true, extractActions: Bool = true, pushTasks: Bool = true) {
            self.autoSummary = autoSummary
            self.extractActions = extractActions
            self.pushTasks = pushTasks
        }
    }

    public func endMeeting(id: String, body: EndMeetingBody = EndMeetingBody()) async throws -> EndMeetingResponse {
        try validatePathId(id, name: "meetingId")
        return try await client.post("/api/meetings/\(id)/end", body: body)
    }

    public func regenerateSummary(id: String) async throws {
        try validatePathId(id, name: "meetingId")
        _ = try await client.post("/api/meetings/\(id)/regenerate-summary", body: EmptyPayload(), as: EmptyResponse.self)
    }

    public struct UpdateMeetingBody: Codable, Sendable {
        public let title: String?
        public init(title: String?) {
            self.title = title
        }
    }

    public func update(id: String, body: UpdateMeetingBody) async throws -> MeetingDetail {
        try validatePathId(id, name: "meetingId")
        return try await client.patch("/api/meetings/\(id)", body: body)
    }

    public func delete(id: String) async throws {
        try validatePathId(id, name: "meetingId")
        _ = try await client.delete("/api/meetings/\(id)", as: EmptyResponse.self)
    }
}

private struct EmptyPayload: Encodable {}
private struct EmptyResponse: Decodable {}
