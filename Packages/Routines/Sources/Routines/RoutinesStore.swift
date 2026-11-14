import Foundation
import Networking
import Observation

/// Routines (desktop's Activity › Scheduled) over `/api/schedules`.
@MainActor
@Observable
public final class RoutinesStore {
    public private(set) var schedules: [Schedule] = []
    public private(set) var runs: [String: [ScheduleRun]] = [:]
    public private(set) var isLoading = false
    /// Set when the list couldn't load and there's nothing to show.
    public private(set) var loadError: String?
    /// Run history that couldn't load, by schedule id.
    public private(set) var runsError: [String: String] = [:]
    /// Templates being added and routines being changed, so their buttons
    /// can't fire twice.
    public private(set) var busy: Set<String> = []
    public var message: String?

    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    private struct ListResponse: Decodable, Sendable { let schedules: [Schedule] }
    private struct RunsResponse: Decodable, Sendable { let runs: [ScheduleRun] }
    private struct RunNowResponse: Decodable, Sendable { let run: ScheduleRun }
    private struct StatusBody: Encodable, Sendable { let status: String }
    private struct Empty: Codable, Sendable {}
    private struct CreateBody: Encodable, Sendable {
        struct Delivery: Encodable, Sendable { let inbox = true }
        struct Context: Encodable, Sendable { let routineId: String }
        let kind: String
        let name: String
        let prompt: String
        let timezone: String
        let scheduleSpec: ScheduleSpec
        let trustMode = "confirm_preview"
        let delivery = Delivery()
        let source = "manual"
        let context: Context
    }

    /// Routines that are still on (finished one-shots drop off the list).
    public var active: [Schedule] {
        schedules.filter { $0.status != "completed" }
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: ListResponse = try await client.get("/api/schedules")
            schedules = response.schedules
            loadError = nil
        } catch {
            if schedules.isEmpty { loadError = UserFacingError.message(for: error) }
        }
    }

    /// Matched by template id, or by name for routines made from chat (as
    /// desktop does with ENGLISH_ROUTINE_NAME_TO_ID).
    public func isAdded(_ template: RoutineTemplate) -> Bool {
        active.contains {
            $0.context?.routineId == template.id
                || $0.name.compare(template.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    /// Adds a routine from the gallery, like desktop's buildCreateScheduleRequest.
    public func add(_ template: RoutineTemplate) async {
        guard !busy.contains(template.id), !isAdded(template) else { return }
        busy.insert(template.id)
        defer { busy.remove(template.id) }
        let body = CreateBody(
            kind: template.recurring ? "RECURRING" : "ONE_SHOT",
            name: template.name,
            prompt: template.prompt,
            timezone: TimeZone.current.identifier,
            scheduleSpec: template.spec.build(),
            context: .init(routineId: template.id)
        )
        do {
            let created: Schedule = try await client.post("/api/schedules", body: body)
            schedules.insert(created, at: 0)
            message = "\(template.name) added"
        } catch {
            message = UserFacingError.message(for: error)
        }
    }

    public func setPaused(_ schedule: Schedule, paused: Bool) async {
        guard let i = schedules.firstIndex(where: { $0.id == schedule.id }), valid(schedule.id),
              !busy.contains(schedule.id) else { return }
        busy.insert(schedule.id)
        defer { busy.remove(schedule.id) }
        let previous = schedules[i].status
        schedules[i].status = paused ? "paused" : "active"
        do {
            let updated: Schedule = try await client.patch("/api/schedules/\(schedule.id)", body: StatusBody(status: paused ? "paused" : "active"))
            if let j = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[j] = updated }
        } catch {
            // The list may have reloaded while the request was out: find the
            // routine again rather than trusting the old index.
            if let j = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[j].status = previous }
            message = UserFacingError.message(for: error)
        }
    }

    public func delete(_ schedule: Schedule) async {
        guard valid(schedule.id), let index = schedules.firstIndex(where: { $0.id == schedule.id }) else { return }
        let removed = schedules.remove(at: index)
        do {
            try await Self.expectingNoContent { _ = try await client.delete("/api/schedules/\(schedule.id)", as: Empty.self) }
            runs[schedule.id] = nil
        } catch let error as APIError where error.isNotFound {
        } catch {
            if !schedules.contains(where: { $0.id == removed.id }) {
                schedules.insert(removed, at: min(index, schedules.count))
            }
            message = "Couldn't delete \(removed.name). \(UserFacingError.message(for: error))"
        }
    }

    /// The gateway answers DELETE with 204 and no body, which the API client
    /// can't decode into a value; the request itself succeeded.
    static func expectingNoContent(_ request: () async throws -> Void) async throws {
        do {
            try await request()
        } catch let error as APIError {
            if case .decoding = error { return }
            throw error
        }
    }

    public func loadRuns(_ schedule: Schedule) async {
        guard valid(schedule.id) else { return }
        do {
            let response: RunsResponse = try await client.get("/api/schedules/\(schedule.id)/runs")
            runs[schedule.id] = response.runs
            runsError[schedule.id] = nil
        } catch {
            runsError[schedule.id] = UserFacingError.message(for: error)
        }
    }

    /// The gateway refuses to run a paused routine or a finished one-shot.
    public func canRunNow(_ schedule: Schedule) -> Bool {
        schedule.status != "paused" && schedule.status != "completed" && !busy.contains(schedule.id)
    }

    public func runNow(_ schedule: Schedule) async {
        guard valid(schedule.id), canRunNow(schedule) else { return }
        busy.insert(schedule.id)
        defer { busy.remove(schedule.id) }
        do {
            let response: RunNowResponse = try await client.post("/api/schedules/\(schedule.id)/run", body: Empty())
            runs[schedule.id, default: []].insert(response.run, at: 0)
            message = "Running \(schedule.name). The result lands in your inbox."
        } catch {
            message = UserFacingError.message(for: error)
        }
    }

    private func valid(_ id: String) -> Bool { (try? validatePathId(id, name: "scheduleId")) != nil }
}
