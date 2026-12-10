import Foundation
@_exported import MeetingsCore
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
    public enum LoadState: Equatable { case idle, loading, loaded, failed(String) }
    public static let cacheKey = "meetings.list"
    static let pageSize = 50

    public private(set) var state: LoadState = .idle
    public private(set) var groups: [MeetingGroup] = []
    public private(set) var totalThisWeek: Int = 0
    public private(set) var totalToday: Int = 0
    /// Every meeting the account can see, including pages not loaded yet.
    public private(set) var totalMeetings: Int = 0
    public private(set) var lastRefreshError: String?
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    public private(set) var loadMoreError: String?

    public let api: MeetingsAPI
    private var cacheOwner: String?
    private var items: [MeetingListItem] = []

    /// A loaded row still says live.
    var hasLiveMeeting: Bool { items.contains { $0.status == .inProgress } }
    private var nextPage = 2
    /// When the first page last loaded, for `refreshIfStale`.
    private var lastLoadedAt: Date?
    nonisolated static let staleAfter: TimeInterval = 30
    private var loadTask: Task<Void, Never>?
    private var refreshQueued = false
    /// Bumped whenever the account changes, so a response for the previous
    /// account is thrown away.
    private var generation = 0
    private var loadedGeneration: Int?
    /// `LocalSnapshotCache.clearCount` when this list started; a later clear
    /// (a sign-out, an expired session) means the list must be reloaded.
    private var snapshotClears = 0

    /// Set by the app's URL handler to push a given meeting onto the stack.
    /// MeetingsScreen observes this and performs the navigation.
    public var pendingDeepLinkMeetingId: String?

    public init(api: MeetingsAPI) {
        self.api = api
    }

    /// Scopes the on-device list and notes to the signed-in account. A new
    /// owner drops whatever the previous account had loaded.
    public func setCacheOwner(_ owner: String?) {
        guard cacheOwner != owner else { return }
        cacheOwner = owner
        MeetingLocalData.setOwner(owner)
        clearInMemory()
        let generation = generation
        Task {
            guard let cached = await LocalSnapshotCache.load([MeetingListItem].self, key: Self.cacheKey, owner: owner),
                  !cached.isEmpty, generation == self.generation, loadedGeneration != generation, items.isEmpty else { return }
            apply(cached)
            if case .failed = state { state = .loaded }
        }
    }

    /// The account the list and notes belong to. Prefer this over
    /// `setCacheOwner`: meetings are per person, not per workspace.
    public func setAccount(userId: String, organizationId: String?) {
        setCacheOwner("\(userId)|\(organizationId ?? "")")
    }

    /// Sign-out: forget the account's meetings in memory.
    public func reset() {
        cacheOwner = nil
        MeetingLocalData.setOwner(nil)
        clearInMemory()
    }

    /// Loads on first show, and again whenever the list on screen is not one
    /// this account loaded (a sign-out cleared the saved copy, or the account
    /// changed).
    public func loadIfNeeded() async {
        if !groups.isEmpty, LocalSnapshotCache.clearCount(key: Self.cacheKey) != snapshotClears {
            clearInMemory()
        }
        guard loadedGeneration != generation || state == .idle else { return }
        await load()
    }

    /// Reloads the first page, keeping older pages already shown. Calls that
    /// arrive while a load runs (a burst of realtime events) collapse into
    /// one more load afterwards.
    public func load() async {
        if let loadTask {
            refreshQueued = true
            await loadTask.value
            return
        }
        let task = Task { await self.performLoad() }
        loadTask = task
        await task.value
        loadTask = nil
        if refreshQueued {
            refreshQueued = false
            await load()
        }
    }

    public func refresh() async {
        await load()
    }

    /// Back in front, or the realtime socket reconnected: changes made while
    /// the socket was closed never arrived, so reload a list that is older
    /// than `staleAfter`.
    public func refreshIfStale() async {
        guard loadTask == nil, Self.isStale(lastLoadedAt: lastLoadedAt, now: .now) else { return }
        await load()
    }

    nonisolated static func isStale(lastLoadedAt: Date?, now: Date) -> Bool {
        guard let lastLoadedAt else { return true }
        return now.timeIntervalSince(lastLoadedAt) > staleAfter
    }

    public func loadMore() async {
        guard hasMore, !isLoadingMore, loadTask == nil else { return }
        let generation = generation
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await api.page(nextPage, limit: Self.pageSize)
            guard generation == self.generation else { return }
            nextPage = page.page + 1
            hasMore = page.hasMore && !page.meetings.isEmpty
            totalMeetings = page.total
            loadMoreError = nil
            apply(Self.appending(page.meetings, to: items))
        } catch {
            guard generation == self.generation, !(error is CancellationError) else { return }
            loadMoreError = UserFacingError.message(for: error)
        }
    }

    public func openMeetingFromDeepLink(id: String) {
        pendingDeepLinkMeetingId = id
    }

    public func meetingById(_ id: String) -> MeetingListItem? {
        items.first { $0.id == id }
    }

    /// The meeting for a link or notification, fetched when it isn't in the
    /// pages loaded so far. Nil when it is gone or not shared with you.
    public func resolveMeeting(id: String) async -> MeetingListItem? {
        if let item = meetingById(id) { return item }
        guard (try? validatePathId(id, name: "meetingId")) != nil else { return nil }
        guard let detail = try? await api.detail(id: id) else { return nil }
        return MeetingListItem(detail: detail)
    }

    /// Deletes on the server, then drops the row without reloading.
    public func delete(id: String) async throws {
        do {
            try await api.delete(id: id)
        } catch let error as APIError where error.isNotFound {
        }
        removeMeeting(id: id)
    }

    /// Drops a meeting that no longer exists (deleted here or elsewhere, or
    /// removed after a recording failed to start).
    public func removeMeeting(id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        totalMeetings = max(totalMeetings - 1, 0)
        apply(items.filter { $0.id != id })
        saveSnapshot()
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

    private func performLoad() async {
        let generation = generation
        if groups.isEmpty { state = .loading }
        do {
            let page = try await api.page(1, limit: Self.pageSize)
            guard generation == self.generation else { return }
            let merged = Self.merging(firstPage: page.meetings, into: items, hasMore: page.hasMore)
            if items.isEmpty { nextPage = page.page + 1 }
            hasMore = page.hasMore
            totalMeetings = page.total
            apply(merged)
            saveSnapshot()
            lastRefreshError = nil
            lastLoadedAt = .now
            loadedGeneration = generation
            state = .loaded
        } catch {
            guard generation == self.generation else { return }
            let message = UserFacingError.message(for: error)
            lastRefreshError = message
            state = groups.isEmpty ? .failed(message) : .loaded
        }
    }

    /// Only the first page: older pages are loaded again as the user scrolls.
    private func saveSnapshot() {
        LocalSnapshotCache.save(Array(items.prefix(Self.pageSize)), key: Self.cacheKey, owner: cacheOwner)
    }

    private func clearInMemory() {
        snapshotClears = LocalSnapshotCache.clearCount(key: Self.cacheKey)
        generation += 1
        loadedGeneration = nil
        items = []
        groups = []
        totalThisWeek = 0
        totalToday = 0
        totalMeetings = 0
        hasMore = false
        nextPage = 2
        lastLoadedAt = nil
        lastRefreshError = nil
        loadMoreError = nil
        state = .idle
    }

    private func apply(_ items: [MeetingListItem]) {
        self.items = items
        let summary = Self.summarize(items, now: Date(), calendar: .current)
        groups = summary.groups
        totalThisWeek = summary.thisWeek
        totalToday = summary.today
        if totalMeetings < items.count { totalMeetings = items.count }
    }

    /// Re-sorts "Up next" and "Recent" and the counts for the current time,
    /// without a reload.
    public func regroupForCurrentTime() {
        let summary = Self.summarize(items, now: Date(), calendar: .current)
        if summary.groups != groups { groups = summary.groups }
        if summary.thisWeek != totalThisWeek { totalThisWeek = summary.thisWeek }
        if summary.today != totalToday { totalToday = summary.today }
    }

    private func updateMeeting(
        id: String,
        transform: (MeetingListItem) -> MeetingListItem
    ) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        next[index] = transform(items[index])
        apply(next)
    }

    private func normalizedTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.localizedCaseInsensitiveCompare("Untitled Meeting") != .orderedSame else {
            return nil
        }
        return trimmed
    }

    // MARK: - Pure list logic

    struct Summary {
        let groups: [MeetingGroup]
        let thisWeek: Int
        let today: Int
    }

    /// Desktop's "Smart" order: "Up next" is scheduled or live meetings starting
    /// from two minutes ago, soonest first; "Recent" is everything else,
    /// newest first.
    static func summarize(_ items: [MeetingListItem], now: Date, calendar: Calendar) -> Summary {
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

        var groups: [MeetingGroup] = []
        if !upNext.isEmpty { groups.append(.init(label: "Up next", items: upNext)) }
        if !recent.isEmpty { groups.append(.init(label: "Recent", items: recent)) }

        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let startOfDay = calendar.startOfDay(for: now)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? now
        let thisWeek = items.filter { $0.startDateForGrouping >= startOfWeek && $0.startDateForGrouping <= now }.count
        let today = items.filter { $0.startDateForGrouping >= startOfDay && $0.startDateForGrouping < endOfDay }.count
        return Summary(groups: groups, thisWeek: thisWeek, today: today)
    }

    /// A fresh first page replaces everything it covers. Older pages loaded
    /// earlier stay (the list doesn't jump back to the top) when the server
    /// has more pages; anything in the first page's range that is missing
    /// from it was deleted and goes.
    static func merging(firstPage: [MeetingListItem], into existing: [MeetingListItem], hasMore: Bool) -> [MeetingListItem] {
        guard hasMore, let oldest = firstPage.map(\.createdAt).min() else { return firstPage }
        let ids = Set(firstPage.map(\.id))
        let older = existing.filter { !ids.contains($0.id) && $0.createdAt < oldest }
        return firstPage + older
    }

    /// The next page, minus rows already shown (new meetings shift pages).
    static func appending(_ page: [MeetingListItem], to existing: [MeetingListItem]) -> [MeetingListItem] {
        let ids = Set(existing.map(\.id))
        return existing + page.filter { !ids.contains($0.id) }
    }
}
