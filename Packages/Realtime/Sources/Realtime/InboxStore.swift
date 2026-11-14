import Foundation
import Networking
import Observation

/// The inbox, like desktop's Activity › Inbox: `/api/inbox` list, unread
/// count, mark read, mark all read, delete. New items also arrive live as
/// `inbox:notification` socket events. Changes show at once and are rolled
/// back if the gateway refuses them.
@MainActor
@Observable
public final class InboxStore {
    public private(set) var items: [InboxNotification] = []
    public private(set) var unreadCount = 0
    public private(set) var isLoading = false
    public private(set) var error: String?
    public var unreadOnly = false

    private let client: APIClient
    @ObservationIgnored private var loadGeneration = 0

    public init(client: APIClient) {
        self.client = client
    }

    private struct ListResponse: Decodable, Sendable { let notifications: [InboxNotification] }
    private struct CountResponse: Decodable, Sendable { let count: Int }
    private struct IdsBody: Encodable, Sendable { let notificationIds: [String] }
    private struct Empty: Codable, Sendable {}

    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let path = "/api/inbox?limit=50\(unreadOnly ? "&unreadOnly=true" : "")"
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let response: ListResponse = try await client.get(path)
            guard generation == loadGeneration else { return }
            items = response.notifications
            error = nil
        } catch APIError.cancelled {
            return
        } catch {
            guard generation == loadGeneration else { return }
            if items.isEmpty { self.error = UserFacingError.message(for: error) }
        }
        await refreshCount()
    }

    public func refreshCount() async {
        if let response: CountResponse = try? await client.get("/api/inbox/unread-count") {
            unreadCount = max(0, response.count)
        }
    }

    /// A live `inbox:notification` event.
    public func insert(_ notification: InboxNotification) {
        guard !items.contains(where: { $0.id == notification.id }) else { return }
        if unreadOnly, notification.read { return }
        items.insert(notification, at: 0)
        if !notification.read { unreadCount += 1 }
    }

    public func markRead(_ notification: InboxNotification) async {
        guard !notification.read, let i = items.firstIndex(where: { $0.id == notification.id }) else { return }
        items[i].read = true
        unreadCount = max(0, unreadCount - 1)
        do {
            _ = try await client.post("/api/inbox/mark-read", body: IdsBody(notificationIds: [notification.id]), as: Empty.self)
        } catch {
            if let j = items.firstIndex(where: { $0.id == notification.id }) { items[j].read = false }
            await refreshCount()
        }
    }

    public func markAllRead() async {
        let before = items
        for i in items.indices { items[i].read = true }
        unreadCount = 0
        do {
            _ = try await client.post("/api/inbox/mark-all-read", body: Empty(), as: Empty.self)
        } catch {
            items = before
            await refreshCount()
        }
    }

    public func delete(_ notification: InboxNotification) async {
        guard (try? validatePathId(notification.id, name: "notificationId")) != nil,
              let index = items.firstIndex(where: { $0.id == notification.id }) else { return }
        let removed = items.remove(at: index)
        if !removed.read { unreadCount = max(0, unreadCount - 1) }
        do {
            _ = try await client.delete("/api/inbox/\(notification.id)", as: Empty.self)
        } catch APIError.notFound {
            return
        } catch {
            items.insert(removed, at: min(index, items.count))
            if !removed.read { unreadCount += 1 }
        }
    }

    /// Forget everything: the account signed out.
    public func reset() {
        loadGeneration += 1
        items = []
        unreadCount = 0
        isLoading = false
        error = nil
        unreadOnly = false
    }
}
