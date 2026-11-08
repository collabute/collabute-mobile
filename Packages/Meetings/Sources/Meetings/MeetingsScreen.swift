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
        .fullScreenCover(item: $recordingSession) { session in
            RecordingScreen(session: session)
                .onDisappear {
                    // Capture identifiers off the (now-finished) session before
                    // we clear it, so we can navigate straight into a detail
                    // screen rendered with skeleton placeholders.
                    let finishedId = session.meetingId
                    let startedAt = session.startedAt ?? Date()
                    recordingSession = nil
                    if let id = finishedId {
                        path.append(MeetingListItem.processingPlaceholder(id: id, startedAt: startedAt))
                    }
                    Task { await store.refresh() }
                }
        }
        .task {
            if store.state == .idle { await store.load() }
            #if DEBUG
            // CB_DEV_OPEN_MEETING=<id>, or "first" for the newest meeting with a transcript.
            if let openId = ProcessInfo.processInfo.environment["CB_DEV_OPEN_MEETING"] {
                let m = openId == "first"
                    ? store.groups.flatMap(\.items).first { $0.hasTranscription && $0.status == .completed }
                    : store.meetingById(openId)
                if let m { path.append(m) }
            }
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_RECORDING"] == "1" {
                recordingSession = makeRecordingSession()
            }
            #endif
        }
        .onChange(of: store.pendingDeepLinkMeetingId) { _, id in
            guard let id, let m = store.meetingById(id) else { return }
            path.append(m)
            store.pendingDeepLinkMeetingId = nil
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.groups.isEmpty {
            switch store.state {
            case .idle, .loading:
                loadingPlaceholder
            case .failed(let msg):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.cb(size: 32))
                        .foregroundStyle(CBColors.warning)
                    Text(msg)
                        .font(.cb(size: 14))
                        .foregroundStyle(CBColors.muted)
                        .multilineTextAlignment(.center)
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
                        .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.s))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded:
                // No meetings yet — still render the list shell so the
                // recordCTA and header search/settings remain reachable.
                list
            }
        } else {
            list
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BigHeader("Meetings", subtitle: subtitle) {
                    GlassPillButton(systemImage: "magnifyingglass") { showSearch = true }
                    GlassPillButton(systemImage: "gearshape") { onSettingsTap() }
                }
                recordCTA
                if case .loaded(isRefreshing: true) = store.state {
                    refreshStatusLine
                } else if let message = store.lastRefreshError {
                    refreshErrorLine(message)
                }
                ForEach(filteredGroups) { g in
                    groupSection(g)
                }
                Color.clear.frame(height: 120)
            }
            .padding(.top, 4)
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $showSearch) {
            searchSheet
        }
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
    }

    private func refreshErrorLine(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.cb(size: 12, weight: .semibold))
            Text(message)
                .font(.cb(size: 12))
                .lineLimit(2)
        }
        .foregroundStyle(CBColors.warning)
        .padding(.horizontal, 20)
    }

    private var filteredGroups: [MeetingGroup] {
        guard !searchQuery.isEmpty else { return store.groups }
        let query = searchQuery.lowercased()
        return store.groups.compactMap { group in
            let filtered = group.items.filter { $0.displayTitle.lowercased().contains(query) }
            return filtered.isEmpty ? nil : MeetingGroup(label: group.label, items: filtered)
        }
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
                        TextField("Search meetings…", text: $searchQuery)
                            .font(.cb(size: 17))
                            .foregroundStyle(CBColors.fg)
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                                searchResults = []
                                searchError = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.cb(size: 20))
                                    .foregroundStyle(CBColors.muted)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(CBColors.card)
                    .cornerRadius(12)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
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
                        .padding(.top, 8)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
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
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            do {
                let results = try await store.api.search(query: trimmed)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    searchResults = results
                    isSearching = false
                    searchError = nil
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    searchResults = []
                    isSearching = false
                    searchError = UserFacingError.message(for: error)
                }
            }
        }
    }

    private var subtitle: String {
        let today = store.groups.first(where: { $0.label == "Today" })?.items.count ?? 0
        return "\(store.totalMeetings) meeting\(store.totalMeetings == 1 ? "" : "s") · \(store.totalThisWeek) this week · \(today) today"
    }

    private var recordCTA: some View {
        Button(action: { recordingSession = makeRecordingSession() }) {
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
    }

    @ViewBuilder
    private func groupSection(_ group: MeetingGroup, allowsCollapse: Bool = true) -> some View {
        let isCollapsed = allowsCollapse && collapsedGroupIDs.contains(group.id)

        VStack(alignment: .leading, spacing: 6) {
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
            .padding(.horizontal, 20)

            if !isCollapsed {
                VStack(spacing: 0) {
                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, m in
                        Button {
                            path.append(m)
                        } label: {
                            MeetingRowView(meeting: m)
                        }
                        .buttonStyle(.cbPress(scale: 0.99, pressedOpacity: 0.92))
                        .contextMenu {
                            if m.viewerAccess?.canDelete ?? (m.viewerAccess?.kind ?? "participant" == "participant") {
                                Button(role: .destructive) {
                                    Task {
                                        try? await store.api.delete(id: m.id)
                                        await store.refresh()
                                    }
                                } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                        if idx < group.items.count - 1 {
                            Rectangle().fill(CBColors.hair).frame(height: 0.5)
                                .padding(.leading, 64)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func toggleGroup(_ id: String) {
        if collapsedGroupIDs.contains(id) {
            collapsedGroupIDs.remove(id)
        } else {
            collapsedGroupIDs.insert(id)
        }
    }

    // MARK: - State views

    private var loadingPlaceholder: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.regular).tint(CBColors.accent)
            Text("Loading meetings…")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.cb(size: 32))
                .foregroundStyle(CBColors.warning)
            Text(message)
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.fgSoft)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try again") { Task { await store.refresh() } }
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .padding(.horizontal, 20).padding(.vertical, 12)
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
