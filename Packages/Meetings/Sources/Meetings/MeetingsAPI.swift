import Foundation
import Networking

public struct MeetingsAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func list(page: Int = 1, limit: Int = 100, status: MeetingStatus? = nil) async throws -> [MeetingListItem] {
        let response = try await listPage(page: page, limit: limit, status: status)
        return response.meetings
    }

    public func listAll(limit: Int = 100, status: MeetingStatus? = nil) async throws -> [MeetingListItem] {
        var page = 1
        var totalPages = 1
        var items: [MeetingListItem] = []

        repeat {
            let response = try await listPage(page: page, limit: limit, status: status)
            items.append(contentsOf: response.meetings)
            totalPages = max(response.totalPages, 1)
            guard !response.meetings.isEmpty else { break }
            page += 1
        } while page <= totalPages

        return items
    }

    private func listPage(page: Int, limit: Int, status: MeetingStatus?) async throws -> MeetingListResponse {
        var path = "/api/meetings?page=\(page)&limit=\(limit)"
        if let status { path += "&status=\(status.rawValue)" }
        return try await client.get(path)
    }

    public func search(query: String, limit: Int = 20) async throws -> [MeetingListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let encodedQuery = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        let response: MeetingSearchResponse = try await client.get("/api/meetings/search?q=\(encodedQuery)&limit=\(limit)")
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

// MARK: - Meeting detail at desktop parity

extension MeetingsAPI {
    public func actions(meetingId: String) async throws -> MeetingActionsResponse {
        try validatePathId(meetingId, name: "meetingId")
        return try await client.get("/api/meetings/\(meetingId)/actions")
    }

    public func dispatchAction(meetingId: String, actionId: String) async throws -> DetectedActionDispatchResponse {
        try validatePathId(meetingId, name: "meetingId")
        try validatePathId(actionId, name: "actionId")
        return try await client.post("/api/meetings/\(meetingId)/actions/\(actionId)/dispatch", body: EmptyPayload())
    }

    private struct ActionStatusBody: Encodable, Sendable { let status: String }

    public func dismissAction(meetingId: String, actionId: String) async throws {
        try validatePathId(meetingId, name: "meetingId")
        try validatePathId(actionId, name: "actionId")
        _ = try await client.patch(
            "/api/meetings/\(meetingId)/actions/\(actionId)",
            body: ActionStatusBody(status: "DISMISSED"),
            as: EmptyResponse.self
        )
    }

    private struct DetectBody: Encodable, Sendable {
        let text: String
        let segmentId: String?
        let startTime: Double?
    }

    /// "What can I do with this?" on a piece of the transcript.
    public func detectAction(meetingId: String, text: String, segmentId: String?, startTime: Double?) async throws -> DetectedAction {
        try validatePathId(meetingId, name: "meetingId")
        let body = DetectBody(text: String(text.prefix(2_000)), segmentId: segmentId, startTime: startTime)
        return try await client.post("/api/meetings/\(meetingId)/actions/detect", body: body)
    }

    public func trail(meetingId: String) async throws -> MeetingTrailResponse {
        try validatePathId(meetingId, name: "meetingId")
        return try await client.get("/api/meetings/\(meetingId)/trail")
    }

    public func prepReport(meetingId: String) async throws -> MeetingPrepReport? {
        try validatePathId(meetingId, name: "meetingId")
        let envelope: MeetingPrepReportEnvelope = try await client.get("/api/meetings/\(meetingId)/prep-report")
        return envelope.report
    }

    private struct PrepGenerateBody: Encodable, Sendable { let regenerate: Bool }

    public func generatePrepReport(calendarEventId: String, regenerate: Bool) async throws -> MeetingPrepReport? {
        try validatePathId(calendarEventId, name: "calendarEventId")
        let envelope: MeetingPrepReportEnvelope = try await client.post(
            "/api/calendar/events/\(calendarEventId)/prep-report",
            body: PrepGenerateBody(regenerate: regenerate)
        )
        return envelope.report
    }

    private struct PrepAnswerBody: Encodable, Sendable { let answer: String }

    public func answerPrepReport(calendarEventId: String, answer: String) async throws -> MeetingPrepReport? {
        try validatePathId(calendarEventId, name: "calendarEventId")
        let envelope: MeetingPrepReportEnvelope = try await client.put(
            "/api/calendar/events/\(calendarEventId)/prep-report/answer",
            body: PrepAnswerBody(answer: answer)
        )
        return envelope.report
    }

    // MARK: Sharing

    public func shareLink(meetingId: String) async -> MeetingShareLink? {
        guard (try? validatePathId(meetingId, name: "meetingId")) != nil else { return nil }
        return try? await client.get("/api/meetings/\(meetingId)/share-link", as: MeetingShareLink.self)
    }

    private struct ShareLinkBody: Encodable, Sendable {
        let accessMode: String
        let expiresInDays: Int
    }

    /// Public links last 7 days, private ones 30, as on desktop.
    public func createShareLink(meetingId: String, isPublic: Bool) async throws -> MeetingShareLink {
        try validatePathId(meetingId, name: "meetingId")
        return try await client.post(
            "/api/meetings/\(meetingId)/share-link",
            body: ShareLinkBody(accessMode: isPublic ? "public" : "private", expiresInDays: isPublic ? 7 : 30)
        )
    }

    public func internalShares(meetingId: String) async throws -> [MeetingInternalShare] {
        try validatePathId(meetingId, name: "meetingId")
        return try await client.get("/api/meetings/\(meetingId)/internal-shares")
    }

    private struct OrgShareBody: Encodable, Sendable { let scope = "organization" }
    private struct DirectShareBody: Encodable, Sendable {
        let scope = "direct"
        let recipientUserIds: [String] = []
        let recipientEmails: [String]
    }
    private struct SharesResult: Decodable, Sendable { let shares: [MeetingInternalShare] }

    public func shareWithWorkspace(meetingId: String) async throws -> [MeetingInternalShare] {
        try validatePathId(meetingId, name: "meetingId")
        let result: SharesResult = try await client.post("/api/meetings/\(meetingId)/internal-shares", body: OrgShareBody())
        return result.shares
    }

    public func share(meetingId: String, withEmails emails: [String]) async throws -> [MeetingInternalShare] {
        try validatePathId(meetingId, name: "meetingId")
        let result: SharesResult = try await client.post(
            "/api/meetings/\(meetingId)/internal-shares",
            body: DirectShareBody(recipientEmails: emails)
        )
        return result.shares
    }

    private struct RevokeDirectBody: Encodable, Sendable { let kind = "direct"; let shareId: String }
    private struct RevokeOrgBody: Encodable, Sendable { let kind = "organization"; let sharedByUserId: String }

    public func revoke(_ share: MeetingInternalShare, meetingId: String) async throws {
        try validatePathId(meetingId, name: "meetingId")
        let path = "/api/meetings/\(meetingId)/internal-shares/revoke"
        if share.scope == "organization" {
            _ = try await client.post(path, body: RevokeOrgBody(sharedByUserId: share.sharedBy.userId), as: EmptyResponse.self)
        } else {
            _ = try await client.post(path, body: RevokeDirectBody(shareId: share.id), as: EmptyResponse.self)
        }
    }
}

private struct EmptyPayload: Encodable, Sendable {}
private struct EmptyResponse: Decodable, Sendable {}
