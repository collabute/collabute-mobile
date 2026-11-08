import Foundation
import SwiftUI
import Observation
import Networking

public enum TasksFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case mine = "Mine"
    case thisWeek = "This week"
    case overdue = "Overdue"
    case fromMeetings = "From meetings"

    public var id: String { rawValue }
}

@Observable
@MainActor
public final class TasksStore {
    public enum LoadState: Equatable { case idle, loading, loaded(isRefreshing: Bool), failed(String) }
    public static let missingTaskIntegrationMessage = "Please integrate Jira or Linear to sync your tasks here."
    public static let cacheKey = "tasks.list"

    public private(set) var state: LoadState = .idle
    public private(set) var all: [ExternalTask] = []
    public private(set) var lastRefreshError: String?
    public var filter: TasksFilter = .all

    public let api: TasksAPI
    private var cacheOwner: String?
    public var currentUserId: String?
    public var pendingDeepLinkTaskId: String?

    /// - Parameter currentUserId: used by the "Mine" filter. Resolved from `AuthUser` in the app.
    public init(api: TasksAPI, currentUserId: String? = nil) {
        self.api = api
        self.currentUserId = currentUserId
    }

    public func setCacheOwner(_ owner: String?) {
        guard cacheOwner != owner else { return }
        cacheOwner = owner
        guard all.isEmpty,
              let cached = LocalSnapshotCache.load([ExternalTask].self, key: Self.cacheKey, owner: owner),
              !cached.isEmpty else {
            return
        }
        all = cached
    }

    public func load() async {
        state = all.isEmpty ? .loading : .loaded(isRefreshing: true)
        do {
            let items = try await api.list()
            all = items
            LocalSnapshotCache.save(items, key: Self.cacheKey, owner: cacheOwner)
            lastRefreshError = nil
            state = .loaded(isRefreshing: false)
        } catch {
            if let apiError = error as? APIError, apiError == .forbidden {
                lastRefreshError = Self.missingTaskIntegrationMessage
                state = all.isEmpty ? .failed(Self.missingTaskIntegrationMessage) : .loaded(isRefreshing: false)
            } else {
                let message = UserFacingError.message(for: error)
                lastRefreshError = message
                state = all.isEmpty ? .failed(message) : .loaded(isRefreshing: false)
            }
        }
    }

    public func refresh() async { await load() }

    public func updateStatus(_ task: ExternalTask, to status: NormalizedTaskStatus) async throws {
        // Optimistic update
        if let idx = all.firstIndex(where: { $0.id == task.id }) {
            all[idx] = ExternalTask(
                id: task.id, providerType: task.providerType, externalId: task.externalId,
                externalKey: task.externalKey, externalUrl: task.externalUrl, title: task.title,
                description: task.description, status: status, priority: task.priority,
                assigneeUserId: task.assigneeUserId, assigneeExternalId: task.assigneeExternalId,
                assigneeName: task.assigneeName, assigneeAvatarUrl: task.assigneeAvatarUrl,
                dueDate: task.dueDate, lastSyncedAt: Date(), createdAt: task.createdAt,
                sourceMeetingId: task.sourceMeetingId, sourceMeetingTitle: task.sourceMeetingTitle
            )
        }
        do {
            let updated = try await api.update(id: task.id, body: .init(status: status))
            if let idx = all.firstIndex(where: { $0.id == updated.id }) { all[idx] = updated }
        } catch {
            // Rollback on failure
            if let idx = all.firstIndex(where: { $0.id == task.id }) {
                all[idx] = task
            }
            throw error
        }
    }

    // MARK: - Derived

    public var visible: [ExternalTask] {
        apply(filter: filter, to: all)
    }

    public var active: [ExternalTask] { visible.filter { !$0.isComplete } }
    public var done: [ExternalTask] { visible.filter { $0.isComplete } }

    public var activeCount: Int { all.filter { !$0.isComplete }.count }
    public var dueThisWeekCount: Int {
        let weekEnd = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
        return all.filter {
            guard let d = $0.dueDate else { return false }
            return d <= weekEnd && !$0.isComplete
        }.count
    }

    private func apply(filter: TasksFilter, to items: [ExternalTask]) -> [ExternalTask] {
        switch filter {
        case .all:
            return items
        case .mine:
            guard let currentUserId else { return items }
            return items.filter { $0.assigneeUserId == currentUserId }
        case .thisWeek:
            let weekEnd = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
            return items.filter {
                guard let d = $0.dueDate else { return false }
                return d <= weekEnd
            }
        case .overdue:
            return items.filter { $0.isOverdue }
        case .fromMeetings:
            return items.filter { $0.sourceMeetingId != nil }
        }
    }

}
