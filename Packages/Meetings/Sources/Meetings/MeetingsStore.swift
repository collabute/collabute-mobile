import Foundation
import SwiftUI
import Observation
import Networking

public struct MeetingGroup: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public let label: String
    public let items: [MeetingListItem]
}

@Observable
@MainActor
public final class MeetingsStore {
    public enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    public private(set) var state: LoadState = .idle
    public private(set) var groups: [MeetingGroup] = []
    public private(set) var totalThisWeek: Int = 0

    public let api: MeetingsAPI

    /// Set by the app's URL handler to push a given meeting onto the stack.
    /// MeetingsScreen observes this and performs the navigation.
    public var pendingDeepLinkMeetingId: String?

    public init(api: MeetingsAPI) {
        self.api = api
    }

    public func load() async {
        state = .loading
        do {
            let items = try await api.list()
            applyItems(items)
            state = .loaded
        } catch {
            state = .failed((error as? APIError)?.userMessage ?? error.localizedDescription)
        }
    }

    public func refresh() async {
        await load()
    }

    public func openMeetingFromDeepLink(id: String) {
        pendingDeepLinkMeetingId = id
    }

    public func meetingById(_ id: String) -> MeetingListItem? {
        groups.flatMap(\.items).first { $0.id == id }
    }

    // MARK: - Private

    private func applyItems(_ items: [MeetingListItem]) {
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)!
        let startOfWeek = calendar.date(
            from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        )!

        var today: [MeetingListItem] = []
        var yesterday: [MeetingListItem] = []
        var week: [MeetingListItem] = []

        for item in items.sorted(by: { $0.startDateForGrouping > $1.startDateForGrouping }) {
            let d = item.startDateForGrouping
            if d >= startOfToday {
                today.append(item)
            } else if d >= startOfYesterday {
                yesterday.append(item)
            } else if d >= startOfWeek {
                week.append(item)
            }
        }

        var out: [MeetingGroup] = []
        if !today.isEmpty     { out.append(.init(label: "Today",     items: today)) }
        if !yesterday.isEmpty { out.append(.init(label: "Yesterday", items: yesterday)) }
        if !week.isEmpty      { out.append(.init(label: "This week", items: week)) }
        self.groups = out
        self.totalThisWeek = today.count + yesterday.count + week.count
    }

}
