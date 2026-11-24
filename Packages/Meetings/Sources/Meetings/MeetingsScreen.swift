import SwiftUI
import DesignSystem
import Networking
import Chat
import Realtime

public struct MeetingsScreen: View {
    @State private var store: MeetingsStore
    @State private var path: [MeetingListItem] = []
    @State private var recordingSession: RecordingSession?
    @State private var showSearch = false
    @State private var searchQuery = ""
    @State private var searchResults: [MeetingListItem] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var collapsedGroupIDs: Set<String> = []
    @State private var pendingDelete: MeetingListItem?
    @State private var notice: String?
    @FocusState private var searchFocused: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let makeRecordingSession: () -> RecordingSession
    let chatClient: ChatClient?
    let chatAPI: ChatAPI?
    let notificationCenter: CBNotificationCenter?
    let onSettingsTap: () -> Void

    public init(
        store: MeetingsStore,
        makeRecordingSession: @escaping () -> RecordingSession,
        chatClient: ChatClient? = nil,
        chatAPI: ChatAPI? = nil,
        notificationCenter: CBNotificationCenter? = nil,
        onSettingsTap: @escaping () -> Void = {}
    ) {
        _store = State(initialValue: store)
        self.makeRecordingSession = makeRecordingSession
        self.chatClient = chatClient
        self.chatAPI = chatAPI
        self.notificationCenter = notificationCenter
        self.onSettingsTap = onSettingsTap
    }

    public var body: some View {
        Group {
            if isSplit {
                splitLayout
            } else {
                NavigationStack(path: $path) {
                    ZStack {
                        CBColors.bg.ignoresSafeArea()
                        content
                    }
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: MeetingListItem.self) { meeting in
                        MeetingDetailScreen(meeting: meeting, store: store, chatClient: chatClient, chatAPI: chatAPI, notificationCenter: notificationCenter)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { noticeBanner }
        .fullScreenCover(item: $recordingSession) { session in
            RecordingScreen(session: session)
                .onDisappear {
                    // Capture identifiers off the (now-finished) session before
                    // we clear it, so we can navigate straight into a detail
                    // screen rendered with skeleton placeholders.
                    let finishedId = session.meetingId
                    let startedAt = session.startedAt ?? Date()
                    if recordingSession?.id == session.id { recordingSession = nil }
                    if let id = finishedId {
                        path.append(MeetingListItem.processingPlaceholder(id: id, startedAt: startedAt))
                    }
                    Task { await store.refresh() }
                }
        }
        .confirmationDialog(
            "Delete this meeting?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { meeting in
            Button("Delete", role: .destructive) { Task { await delete(meeting) } }
        } message: { _ in
            Text("The recording, transcript and notes are removed for everyone.")
        }
        .task {
            await store.loadIfNeeded()
            #if DEBUG
            // CB_DEV_OPEN_MEETING=<id>, or "first" for the newest meeting with a transcript.
            if let openId = ProcessInfo.processInfo.environment["CB_DEV_OPEN_MEETING"] {
                let m = openId == "first"
                    ? store.groups.flatMap(\.items).first { $0.hasTranscription && $0.status == .completed }
                    : await store.resolveMeeting(id: openId)
                if let m { path.append(m) }
            }
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_RECORDING"] == "1" {
                recordingSession = makeRecordingSession()
            }
            #endif
        }
        .task(id: store.pendingDeepLinkMeetingId) {
            await openPendingDeepLink()
        }
        .task(id: store.hasLiveMeeting) {
            await refreshWhileLive()
        }
    }

    /// No socket event says a live meeting was deleted (the Mac removes one
    /// whose recording never started) or ended late (it retries the end call
    /// for about 30 minutes), so recheck while any row says live.
    private func refreshWhileLive() async {
        while store.hasLiveMeeting {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await store.refresh()
        }
    }

    /// A meeting from a notification or link opens even when it isn't in the
    /// pages loaded so far.
    private func openPendingDeepLink() async {
        guard let id = store.pendingDeepLinkMeetingId else { return }
        let meeting = await store.resolveMeeting(id: id)
        guard store.pendingDeepLinkMeetingId == id else { return }
        store.pendingDeepLinkMeetingId = nil
        guard let meeting else {
            notice = "That meeting isn't available. It may have been deleted."
            return
        }
        if path.last?.id != meeting.id { path.append(meeting) }
    }

    private func delete(_ meeting: MeetingListItem) async {
        do {
            try await store.delete(id: meeting.id)
        } catch {
            notice = UserFacingError.message(for: error)
        }
    }

    private var isSplit: Bool { horizontalSizeClass == .regular }

    /// On a wide display (iPhone Duo open) the list and the open meeting sit
    /// side by side. The open meeting is the last one in `path`, so opening or
    /// closing the phone keeps the same meeting on screen.
    private var splitLayout: some View {
        HStack(spacing: 0) {
            ZStack {
                CBColors.bg.ignoresSafeArea()
                content
            }
            .frame(width: CBLayout.sidebarWidth)
            Rectangle()
                .fill(CBColors.hair)
                .frame(width: 0.5)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            NavigationStack {
                Group {
                    if let meeting = path.last {
                        MeetingDetailScreen(
                            meeting: meeting,
                            store: store,
                            chatClient: chatClient,
                            chatAPI: chatAPI,
                            notificationCenter: notificationCenter,
                            onClose: { path.removeAll() }
                        )
                        .id(meeting.id)
                    } else {
                        noSelection
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var noSelection: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.cb(size: 24))
                .foregroundStyle(CBColors.muted)
                .accessibilityHidden(true)
            Text("Pick a meeting to see its notes")
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(CBColors.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CBColors.bg.ignoresSafeArea())
    }

    @ViewBuilder
    private var content: some View {
        if store.groups.isEmpty {
            switch store.state {
            case .idle, .loading:
                loadingPlaceholder
            case .failed(let msg):
                errorState(msg)
            case .loaded:
                // No meetings yet: the list shell keeps Record, search and
                // settings reachable.
                list
            }
        } else {
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                BigHeader("Meetings", subtitle: subtitle) {
                    GlassPillButton(systemImage: "magnifyingglass") { showSearch = true }
                        .accessibilityLabel("Search meetings")
                    GlassPillButton(systemImage: "gearshape") { onSettingsTap() }
                        .accessibilityLabel("Settings")
                }
                recordCTA
                    .padding(.bottom, 16)
                if case .loaded(isRefreshing: true) = store.state {
                    refreshStatusLine
                        .padding(.bottom, 16)
                } else if let message = store.lastRefreshError {
                    refreshErrorLine(message)
                        .padding(.bottom, 16)
                }
                if store.groups.isEmpty, case .loaded = store.state {
                    emptyState
                }
                ForEach(store.groups) { g in
                    groupSection(g)
                }
                if store.hasMore {
                    loadMoreRow
                }
                Color.clear.frame(height: 120)
            }
            .padding(.top, 4)
            .cbReadableWidth()
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $showSearch) {
            searchSheet
        }
    }

    private var loadMoreRow: some View {
        HStack(spacing: 8) {
            if let error = store.loadMoreError {
                Text(error).font(.cb(size: 12)).foregroundStyle(CBColors.warning)
                Button("Try again") { Task { await store.loadMore() } }
                    .font(.cb(size: 13, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(minHeight: 44)
            } else {
                ProgressView().controlSize(.small).tint(CBColors.muted)
                Text("Loading more meetings").font(.cb(size: 12)).foregroundStyle(CBColors.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.top, 8)
        .onAppear { Task { await store.loadMore() } }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.cb(size: 24))
                .foregroundStyle(CBColors.muted)
            Text("No meetings yet")
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text("Record one here, or connect your calendar in Settings to see what's coming up.")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 40)
    }

    private var refreshStatusLine: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(CBColors.muted)
            Text("Refreshing meetings")
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.muted)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private func refreshErrorLine(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.cb(size: 12, weight: .semibold))
            Text("\(message) Showing meetings saved on this iPhone.")
                .font(.cb(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(CBColors.warning)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private var searchSheet: some View {
        NavigationStack {
            ZStack {
                CBColors.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.cb(size: 17))
                            .foregroundStyle(CBColors.muted)
                            .accessibilityHidden(true)
                        TextField("Search meetings…", text: $searchQuery)
                            .font(.cb(size: 17))
                            .foregroundStyle(CBColors.fg)
                            .focused($searchFocused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Search meetings")
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                                searchResults = []
                                searchError = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.cb(size: 20))
                                    .foregroundStyle(CBColors.muted)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 4)
                    .padding(.vertical, 2)
                    .background(CBColors.card)
                    .cornerRadius(12)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                ForEach(store.groups) { g in
                                    groupSection(g)
                                }
                            } else if isSearching {
                                ProgressView()
                                    .controlSize(.regular)
                                    .tint(CBColors.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 60)
                                    .accessibilityLabel("Searching")
                            } else if let searchError {
                                Text(searchError)
                                    .font(.cb(size: 15))
                                    .foregroundStyle(CBColors.muted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 60)
                            } else if !searchResults.isEmpty {
                                groupSection(
                                    MeetingGroup(label: "Results", items: searchResults),
                                    allowsCollapse: false
                                )
                            } else {
                                Text("No meetings found")
                                    .font(.cb(size: 15))
                                    .foregroundStyle(CBColors.muted)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 60)
                            }
                            Color.clear.frame(height: 120)
                        }
                        .padding(.top, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { searchFocused = true }
            .onChange(of: searchQuery) { _, newValue in
                scheduleSearch(newValue)
            }
            .onDisappear {
                searchTask?.cancel()
                searchQuery = ""
                searchResults = []
                searchError = nil
                isSearching = false
            }
        }
    }

    private func scheduleSearch(_ query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            searchResults = []
            searchError = nil
            return
        }

        isSearching = true
        searchError = nil
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let results = try await store.api.search(query: trimmed)
                guard !Task.isCancelled else { return }
                searchResults = results
                isSearching = false
                searchError = nil
            } catch {
                guard !Task.isCancelled else { return }
                searchResults = []
                isSearching = false
                searchError = UserFacingError.message(for: error)
            }
        }
    }

    private var subtitle: String {
        let total = store.totalMeetings
        return "\(total) meeting\(total == 1 ? "" : "s") · \(store.totalThisWeek) this week · \(store.totalToday) today"
    }

    private var recordCTA: some View {
        Button(action: {
            guard recordingSession == nil, !RecordingSession.isInProgress else { return }
            recordingSession = makeRecordingSession()
        }) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().fill(CBColors.fg.opacity(0.04))
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder(CBColors.hair, lineWidth: 0.5))
                    Circle()
                        .fill(CBColors.record)
                        .frame(width: 14, height: 14)
                        .shadow(color: CBColors.record.opacity(0.4), radius: 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capture a meeting")
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                    Text("Tap to start recording")
                        .font(.cb(size: 12))
                        .foregroundStyle(CBColors.muted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.cb(size: 12, weight: .semibold))
                    .foregroundStyle(CBColors.muted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: CBRadius.l)
                    .fill(CBColors.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: CBRadius.l)
                            .strokeBorder(CBColors.hair, lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.92))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Capture a meeting")
        .accessibilityHint("Starts recording")
        .accessibilityAddTraits(.isButton)
    }

    /// Header and rows are direct children of the lazy stack, so a long
    /// "Recent" list only builds the rows on screen.
    @ViewBuilder
    private func groupSection(_ group: MeetingGroup, allowsCollapse: Bool = true) -> some View {
        let isCollapsed = allowsCollapse && collapsedGroupIDs.contains(group.id)

        Button {
            guard allowsCollapse else { return }
            withAnimation(CBMotion.fast) {
                toggleGroup(group.id)
            }
        } label: {
            HStack(spacing: 8) {
                Text(group.label.uppercased())
                    .font(.cb(size: 13, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(CBColors.mutedStrong)
                Text("\(group.items.count)")
                    .font(.cb(size: 11))
                    .foregroundStyle(CBColors.muted)
                Spacer(minLength: 8)
                if allowsCollapse {
                    Image(systemName: "chevron.down")
                        .font(.cb(size: 11, weight: .bold))
                        .foregroundStyle(CBColors.muted)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
        .padding(.horizontal, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.label), \(group.items.count) meeting\(group.items.count == 1 ? "" : "s")")
        .accessibilityValue(allowsCollapse ? (isCollapsed ? "Collapsed" : "Expanded") : "")
        .accessibilityAddTraits(allowsCollapse ? [.isHeader, .isButton] : .isHeader)

        if !isCollapsed {
            ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, m in
                VStack(spacing: 0) {
                    Button {
                        showSearch = false
                        if isSplit { path = [m] } else { path.append(m) }
                    } label: {
                        MeetingRowView(meeting: m)
                            .background {
                                if isSplit, path.last?.id == m.id {
                                    RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous)
                                        .fill(CBColors.secondary)
                                }
                            }
                    }
                    .buttonStyle(.cbPress(scale: 0.99, pressedOpacity: 0.92))
                    .contextMenu {
                        if canDelete(m) {
                            Button(role: .destructive) { pendingDelete = m } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                    .accessibilityActions {
                        if canDelete(m) {
                            Button("Delete") { pendingDelete = m }
                        }
                    }
                    if idx < group.items.count - 1 {
                        Rectangle().fill(CBColors.hair).frame(height: 0.5)
                            .padding(.leading, 64)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        Color.clear.frame(height: 10)
            .accessibilityHidden(true)
    }

    private func canDelete(_ m: MeetingListItem) -> Bool {
        m.viewerAccess?.canDelete ?? (m.viewerAccess?.kind ?? "participant" == "participant")
    }

    private func toggleGroup(_ id: String) {
        if collapsedGroupIDs.contains(id) {
            collapsedGroupIDs.remove(id)
        } else {
            collapsedGroupIDs.insert(id)
        }
    }

    // MARK: - State views

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            Text(notice)
                .font(.cb(size: 13, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .multilineTextAlignment(.center)
                .padding(.horizontal, CBSpacing.l)
                .padding(.vertical, CBSpacing.m)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, CBSpacing.page)
                .padding(.bottom, 100)
                .transition(.opacity)
                .onAppear { AccessibilityNotification.Announcement(notice).post() }
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { self.notice = nil }
                }
        }
    }

    private var loadingPlaceholder: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.regular).tint(CBColors.accent)
            Text("Loading meetings…")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.cb(size: 32))
                .foregroundStyle(CBColors.warning)
                .accessibilityHidden(true)
            Text(message)
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.fgSoft)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            #if DEBUG
            Text("API: \(CBEnvironment.apiURL.absoluteString)")
                .font(.cbMono(size: 11))
                .foregroundStyle(CBColors.mutedStrong)
                .padding(.horizontal, 20)
            #endif
            Button("Try again") { Task { await store.refresh() } }
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(minHeight: 44)
                .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.s))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row

struct MeetingRowView: View {
    let meeting: MeetingListItem
    var body: some View {
        HStack(spacing: 12) {
            DateBadge(date: meeting.startDateForGrouping)
            VStack(alignment: .leading, spacing: 6) {
                Text(meeting.displayTitle)
                    .font(.cb(size: 15, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                statusLine
                if let snippet = meeting.search?.snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(.cb(size: 12))
                        .foregroundStyle(CBColors.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 4)
            AvatarStack(names: (meeting.participantsPreview ?? []).compactMap { $0.displayName ?? $0.email })
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        var parts = [meeting.displayTitle]
        switch meeting.status {
        case .inProgress: parts.append("Live now")
        case .processing: parts.append("Writing up the notes")
        case .failed: parts.append("Couldn't process")
        default: break
        }
        parts.append(meeting.startDateForGrouping.formatted(date: .abbreviated, time: .shortened))
        if let length = Self.length(meeting) { parts.append(length) }
        if meeting.isMeetingRoom { parts.append("Meeting Room") }
        if meeting.prep != nil { parts.append("Prep is ready") }
        if let sharedBy = meeting.viewerAccess?.sharedBy, meeting.viewerAccess?.kind != "participant" {
            parts.append("Shared by \(sharedBy.name ?? sharedBy.email ?? "someone")")
        }
        let people = meeting.participantCount
        if people > 0 { parts.append("\(people) \(people == 1 ? "person" : "people")") }
        if let snippet = meeting.search?.snippet, !snippet.isEmpty { parts.append(snippet) }
        return parts.joined(separator: ", ")
    }

    /// Desktop's status line (`meeting-library-row.tsx`).
    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 6) {
            switch meeting.status {
            case .inProgress:
                Circle().fill(CBColors.record).frame(width: 6, height: 6)
                Text("Live now").foregroundStyle(CBColors.record)
            case .processing:
                ProgressView().controlSize(.mini).tint(CBColors.muted)
                Text("Writing up the notes").foregroundStyle(CBColors.muted)
            case .failed:
                Text("Couldn't process").foregroundStyle(CBColors.destructive)
            case .scheduled:
                Text(meeting.startDateForGrouping.formatted(date: .omitted, time: .shortened)).foregroundStyle(CBColors.muted)
                if let until = Self.relative(to: meeting.scheduledStart ?? meeting.startDateForGrouping) {
                    Text("· \(until)").foregroundStyle(CBColors.accent)
                }
            default:
                Text(meeting.startDateForGrouping.formatted(date: .omitted, time: .shortened)).foregroundStyle(CBColors.muted)
                if let length = Self.length(meeting) {
                    Text("· \(length)").foregroundStyle(CBColors.muted)
                }
            }
            if meeting.prep != nil {
                Text("· Prep is ready").foregroundStyle(CBColors.accent)
            }
            if meeting.isMeetingRoom {
                Text("Meeting Room")
                    .font(.cb(size: 11, weight: .medium))
                    .foregroundStyle(CBColors.mutedStrong)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(CBColors.fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .lineLimit(1)
            }
            if let sharedBy = meeting.viewerAccess?.sharedBy, meeting.viewerAccess?.kind != "participant" {
                Text("· Shared by \(sharedBy.name ?? sharedBy.email ?? "someone")").foregroundStyle(CBColors.muted).lineLimit(1)
            }
        }
        .font(.cb(size: 12))
    }

    static func relative(to date: Date) -> String? {
        let seconds = date.timeIntervalSinceNow
        guard seconds > 0, seconds < 24 * 3600 else { return nil }
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "in \(max(minutes, 1))m" : "in \(minutes / 60)h"
    }

    static func length(_ meeting: MeetingListItem) -> String? {
        guard let start = meeting.actualStart, let end = meeting.actualEnd, end > start else { return nil }
        let minutes = Int(end.timeIntervalSince(start) / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(max(minutes, 1)) min"
    }
}
