import Foundation
import Networking
import Observation

/// The inbox, like desktop's Activity › Inbox: `/api/inbox` list, unread
/// count, mark read, mark all read, delete. New items also arrive live as
/// `inbox:notification` socket events.
@MainActor
@Observable
public final class InboxStore {
    public private(set) var items: [InboxNotification] = []
    public private(set) var unreadCount = 0
    public private(set) var isLoading = false
    public private(set) var error: String?
    public var unreadOnly = false

    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    private struct ListResponse: Decodable, Sendable { let notifications: [InboxNotification] }
    private struct CountResponse: Decodable, Sendable { let count: Int }
    private struct IdsBody: Encodable, Sendable { let notificationIds: [String] }
    private struct Empty: Codable, Sendable {}

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: ListResponse = try await client.get("/api/inbox?limit=50\(unreadOnly ? "&unreadOnly=true" : "")")
            items = response.notifications
            error = nil
        } catch {
            if items.isEmpty { self.error = UserFacingError.message(for: error) }
        }
        await refreshCount()
    }

    public func refreshCount() async {
        if let response: CountResponse = try? await client.get("/api/inbox/unread-count") {
            unreadCount = response.count
        }
    }

    /// A live `inbox:notification` event.
    public func insert(_ notification: InboxNotification) {
        guard !items.contains(where: { $0.id == notification.id }) else { return }
        items.insert(notification, at: 0)
        if !notification.read { unreadCount += 1 }
    }

    public func markRead(_ notification: InboxNotification) async {
        guard !notification.read, let i = items.firstIndex(where: { $0.id == notification.id }) else { return }
        items[i].read = true
        unreadCount = max(0, unreadCount - 1)
        _ = try? await client.post("/api/inbox/mark-read", body: IdsBody(notificationIds: [notification.id]), as: Empty.self)
    }

    public func markAllRead() async {
        for i in items.indices { items[i].read = true }
        unreadCount = 0
        _ = try? await client.post("/api/inbox/mark-all-read", body: Empty(), as: Empty.self)
    }

    public func delete(_ notification: InboxNotification) async {
        items.removeAll { $0.id == notification.id }
        if !notification.read { unreadCount = max(0, unreadCount - 1) }
        guard (try? validatePathId(notification.id, name: "notificationId")) != nil else { return }
        _ = try? await client.delete("/api/inbox/\(notification.id)", as: Empty.self)
    }
}
