import Foundation
import Networking
import Observation

/// A background job the agent runs (desktop `shared/agent-jobs.ts`,
/// meeting-service AgentJobDto).
public struct AgentJob: Decodable, Sendable, Hashable, Identifiable {
    public struct Approval: Decodable, Sendable, Hashable {
        public let kind: String?
        public let question: String
    }

    public let id: String
    public let title: String
    /// queued, running, needs_you, done, failed, cancelled.
    public let status: String
    public let detail: String?
    public let progress: Double?
    /// The job's own chat session.
    public let conversationId: String
    public let approval: Approval?
    public let error: String?
    public let createdAt: Date?
    public let finishedAt: Date?

    public var isActive: Bool { ["queued", "running", "needs_you"].contains(status) }
    public var needsYou: Bool { status == "needs_you" }
}

/// Desktop's Activity › Jobs over `/api/agent-jobs`.
@MainActor
@Observable
public final class JobsStore {
    public private(set) var jobs: [AgentJob] = []
    public private(set) var isLoading = false
    public private(set) var busy: Set<String> = []
    /// An approve/deny/cancel that failed.
    public var message: String?
    /// Why the list could not load; set only while there is nothing to show.
    public private(set) var loadError: String?

    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    private struct ListResponse: Decodable, Sendable { let jobs: [AgentJob] }
    private struct Empty: Codable, Sendable {}

    public var needingYou: Int { jobs.filter(\.needsYou).count }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: ListResponse = try await client.get("/api/agent-jobs")
            jobs = response.jobs.sorted {
                ($0.needsYou ? 0 : $0.isActive ? 1 : 2, -($0.createdAt?.timeIntervalSince1970 ?? 0))
                    < ($1.needsYou ? 0 : $1.isActive ? 1 : 2, -($1.createdAt?.timeIntervalSince1970 ?? 0))
            }
            loadError = nil
        } catch APIError.cancelled {
            return
        } catch {
            loadError = jobs.isEmpty ? UserFacingError.message(for: error) : nil
        }
    }

    /// Forget everything: the account signed out.
    public func reset() {
        jobs = []
        busy = []
        isLoading = false
        message = nil
        loadError = nil
    }

    /// approve, deny or cancel.
    public func act(_ action: String, on job: AgentJob) async {
        guard ["approve", "deny", "cancel"].contains(action),
              (try? validatePathId(job.id, name: "jobId")) != nil else { return }
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        do {
            _ = try await client.post("/api/agent-jobs/\(job.id)/\(action)", body: Empty(), as: Empty.self)
        } catch {
            message = UserFacingError.message(for: error)
        }
        await load()
    }
}
