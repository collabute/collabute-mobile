import Foundation
import SwiftUI
import Observation
import Networking
import Realtime

public struct MeetingGroup: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public let label: String
    public let items: [MeetingListItem]
}

@Observable
@MainActor
public final class MeetingsStore {
    public enum LoadState: Equatable { case idle, loading, loaded(isRefreshing: Bool), failed(String) }
    public static let cacheKey = "meetings.list"

    public private(set) var state: LoadState = .idle
    public private(set) var groups: [MeetingGroup] = []
    public private(set) var totalThisWeek: Int = 0
    public private(set) var totalMeetings: Int = 0
    public private(set) var lastRefreshError: String?

    public let api: MeetingsAPI
    private var cacheOwner: String?

    /// Set by the app's URL handler to push a given meeting onto the stack.
    /// MeetingsScreen observes this and performs the navigation.
    public var pendingDeepLinkMeetingId: String?

    public init(api: MeetingsAPI) {
        self.api = api
    }

    public func setCacheOwner(_ owner: String?) {
        guard cacheOwner != owner else { return }
        cacheOwner = owner
        guard groups.isEmpty,
              let cached = LocalSnapshotCache.load([MeetingListItem].self, key: Self.cacheKey, owner: owner),
              !cached.isEmpty else {
            return
        }
        applyItems(cached)
    }

    public func load() async {
        state = groups.isEmpty ? .loading : .loaded(isRefreshing: true)
        do {
            let items = try await api.listAll()
            applyItems(items)
            LocalSnapshotCache.save(items, key: Self.cacheKey, owner: cacheOwner)
            lastRefreshError = nil
            state = .loaded(isRefreshing: false)
        } catch {
            let message = UserFacingError.message(for: error)
            lastRefreshError = message
            state = groups.isEmpty ? .failed(message) : .loaded(isRefreshing: false)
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

    public func applyStatusChange(_ change: MeetingStatusChange) {
        guard let status = MeetingStatus(rawValue: change.newStatus) else { return }
        updateMeeting(id: change.meetingId) { item in
            let hasTranscription = item.hasTranscription
                || status == .transcriptReady
                || status == .completed
            return item.replacing(
                title: normalizedTitle(change.title) ?? item.title,
                status: status,
                hasTranscription: hasTranscription
            )
        }
    }

    public func applyOverviewCompleted(_ overview: MeetingOverviewCompleted) {
        updateMeeting(id: overview.meetingId) { item in
            item.replacing(
                title: normalizedTitle(overview.title) ?? item.title,
                status: item.status == .completed ? .completed : .transcriptReady,
                hasTranscription: true
            )
        }
    }

    public func applyDetailSnapshot(_ detail: MeetingDetail) {
        updateMeeting(id: detail.id) { item in
            let hasTranscription = detail.hasTranscription
                || detail.status == .transcriptReady
                || detail.status == .completed
            return item.replacing(
                title: normalizedTitle(detail.title ?? "") ?? item.title,
                status: detail.status,
                hasTranscription: hasTranscription,
                taskCount: detail.taskCount
            )
        }
    }

    // MARK: - Private

    /// Desktop's "Smart" order: "Up next" is scheduled or live meetings starting
    /// from two minutes ago, soonest first; "Recent" is everything else,
    /// newest first.
    private func applyItems(_ items: [MeetingListItem]) {
        let now = Date()
        let cutoff = now.addingTimeInterval(-120)
        var upNext: [MeetingListItem] = []
        var recent: [MeetingListItem] = []
        for item in items {
            let isUpcoming = (item.status == .scheduled || item.status == .inProgress)
                && (item.scheduledStart ?? item.startDateForGrouping) >= cutoff
            if isUpcoming {
                upNext.append(item)
            } else {
                recent.append(item)
            }
        }
        upNext.sort { $0.startDateForGrouping < $1.startDateForGrouping }
        recent.sort { $0.startDateForGrouping > $1.startDateForGrouping }

        var out: [MeetingGroup] = []
        if !upNext.isEmpty { out.append(.init(label: "Up next", items: upNext)) }
        if !recent.isEmpty { out.append(.init(label: "Recent", items: recent)) }
        self.groups = out

        let calendar = Calendar.current
        let startOfWeek = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
        self.totalThisWeek = items.filter { $0.startDateForGrouping >= startOfWeek && $0.startDateForGrouping <= now }.count
        self.totalMeetings = items.count
    }

    private func updateMeeting(
        id: String,
        transform: (MeetingListItem) -> MeetingListItem
    ) {
        groups = groups.map { group in
            MeetingGroup(
                label: group.label,
                items: group.items.map { item in
                    item.id == id ? transform(item) : item
                }
            )
        }
    }

    private func normalizedTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.localizedCaseInsensitiveCompare("Untitled Meeting") != .orderedSame else {
            return nil
        }
        return trimmed
    }

}
