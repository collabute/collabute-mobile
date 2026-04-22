import Foundation

public enum TaskProviderType: String, Codable, Sendable {
    case linear = "LINEAR"
    case jira   = "JIRA"
    case asana  = "ASANA"
    case monday = "MONDAY"

    public var displayName: String {
        switch self {
        case .linear: "Linear"
        case .jira:   "Jira"
        case .asana:  "Asana"
        case .monday: "Monday"
        }
    }
}

public enum NormalizedTaskStatus: String, Codable, Sendable, CaseIterable {
    case backlog    = "BACKLOG"
    case todo       = "TODO"
    case inProgress = "IN_PROGRESS"
    case inReview   = "IN_REVIEW"
    case done       = "DONE"
    case cancelled  = "CANCELLED"

    public var label: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "Todo"
        case .inProgress: "In progress"
        case .inReview: "In review"
        case .done: "Done"
        case .cancelled: "Cancelled"
        }
    }
}

public enum NormalizedTaskPriority: String, Codable, Sendable, CaseIterable {
    case none   = "NONE"
    case low    = "LOW"
    case medium = "MEDIUM"
    case high   = "HIGH"
    case urgent = "URGENT"

    public var label: String {
        switch self {
        case .none: "None"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .urgent: "Urgent"
        }
    }
}

public struct ExternalTask: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let providerType: TaskProviderType
    public let externalId: String
    public let externalKey: String
    public let externalUrl: String
    public let title: String
    public let description: String?
    public let status: NormalizedTaskStatus
    public let priority: NormalizedTaskPriority
    public let assigneeUserId: String?
    public let assigneeExternalId: String?
    public let assigneeName: String?
    public let assigneeAvatarUrl: String?
    public let dueDate: Date?
    public let lastSyncedAt: Date
    public let createdAt: Date
    public let sourceMeetingId: String?
    public let sourceMeetingTitle: String?

    public init(
        id: String, providerType: TaskProviderType, externalId: String,
        externalKey: String, externalUrl: String, title: String,
        description: String?, status: NormalizedTaskStatus,
        priority: NormalizedTaskPriority, assigneeUserId: String?,
        assigneeExternalId: String?, assigneeName: String?,
        assigneeAvatarUrl: String?, dueDate: Date?,
        lastSyncedAt: Date, createdAt: Date,
        sourceMeetingId: String? = nil, sourceMeetingTitle: String? = nil
    ) {
        self.id = id; self.providerType = providerType; self.externalId = externalId
        self.externalKey = externalKey; self.externalUrl = externalUrl; self.title = title
        self.description = description; self.status = status; self.priority = priority
        self.assigneeUserId = assigneeUserId; self.assigneeExternalId = assigneeExternalId
        self.assigneeName = assigneeName; self.assigneeAvatarUrl = assigneeAvatarUrl
        self.dueDate = dueDate; self.lastSyncedAt = lastSyncedAt; self.createdAt = createdAt
        self.sourceMeetingId = sourceMeetingId
        self.sourceMeetingTitle = sourceMeetingTitle
    }
}

public struct ExternalTasksListResponse: Codable, Sendable {
    public let tasks: [ExternalTask]
    public let total: Int
}

// MARK: - Helpers

public extension ExternalTask {
    var isOverdue: Bool {
        guard let dueDate else { return false }
        return dueDate < Date() && status != .done && status != .cancelled
    }

    var isComplete: Bool { status == .done || status == .cancelled }
}
