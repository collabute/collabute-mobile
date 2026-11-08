import Foundation
import Networking

public struct TasksAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func list(status: NormalizedTaskStatus? = nil, providerType: TaskProviderType? = nil) async throws -> [ExternalTask] {
        var query: [String] = []
        if let status { query.append("status=\(status.rawValue)") }
        if let providerType { query.append("providerType=\(providerType.rawValue)") }
        let path = "/api/external-tasks" + (query.isEmpty ? "" : "?\(query.joined(separator: "&"))")
        let response: ExternalTasksListResponse = try await client.get(path)
        return response.tasks
    }

    public func detail(id: String) async throws -> ExternalTask {
        try validatePathId(id, name: "taskId")
        // Backend sometimes wraps the task in `{ task: ... }`, sometimes not. The
        // envelope unwrap in APIClient handles `{success, data}` — here we try
        // raw decode first, then the `{task}` wrapper.
        do {
            return try await client.get("/api/external-tasks/\(id)")
        } catch APIError.decoding {
            let wrapper: TaskWrapper = try await client.get("/api/external-tasks/\(id)")
            guard let task = wrapper.task else { throw APIError.notFound }
            return task
        }
    }

    public struct UpdateBody: Codable, Sendable {
        public let status: NormalizedTaskStatus?
        public let priority: NormalizedTaskPriority?
        public let title: String?
        public let assigneeExternalId: String?
        public let dueDate: Date?
        public init(status: NormalizedTaskStatus? = nil, priority: NormalizedTaskPriority? = nil, title: String? = nil, assigneeExternalId: String? = nil, dueDate: Date? = nil) {
            self.status = status; self.priority = priority; self.title = title
            self.assigneeExternalId = assigneeExternalId; self.dueDate = dueDate
        }
    }

    public func update(id: String, body: UpdateBody) async throws -> ExternalTask {
        try validatePathId(id, name: "taskId")
        return try await client.patch("/api/external-tasks/\(id)", body: body)
    }

    public struct InsightResponse: Codable, Sendable {
        public let insight: String?
    }

    private struct InsightBody: Codable, Sendable {
        let providerType: String
    }

    /// The task service only generates insights for Linear and Jira tasks and
    /// rejects a request without `providerType`.
    public func insight(id: String, providerType: TaskProviderType) async throws -> String? {
        try validatePathId(id, name: "taskId")
        guard providerType == .linear || providerType == .jira else { return nil }
        let response: InsightResponse = try await client.post(
            "/api/tasks/\(id)/ai/insight",
            body: InsightBody(providerType: providerType.rawValue)
        )
        return response.insight
    }

    private struct TaskWrapper: Codable, Sendable {
        let task: ExternalTask?
    }

    private struct Empty: Codable {}
}
