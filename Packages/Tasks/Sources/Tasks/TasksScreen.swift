import SwiftUI
import DesignSystem
import Chat

public struct TasksScreen: View {
    @State private var store: TasksStore
    @State private var path: [ExternalTask] = []
    @State private var showSearch = false
    @State private var searchQuery = ""
    @State private var showCreateTask = false

    let chatClient: ChatClient?
    let onSettingsTap: () -> Void

    public init(store: TasksStore, chatClient: ChatClient? = nil, onSettingsTap: @escaping () -> Void = {}) {
        _store = State(initialValue: store)
        self.chatClient = chatClient
        self.onSettingsTap = onSettingsTap
    }

    public var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                CBColors.bg.ignoresSafeArea()
                content
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ExternalTask.self) { task in
                TaskDetailScreen(task: task, store: store, chatClient: chatClient)
            }
        }
        .task {
            if store.state == .idle { await store.load() }
            #if DEBUG
            if let id = ProcessInfo.processInfo.environment["CB_DEV_OPEN_TASK"],
               let t = store.all.first(where: { $0.id == id || $0.externalKey == id }) {
                path.append(t)
            }
            #endif
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.all.isEmpty {
            switch store.state {
            case .idle, .loading: loadingPlaceholder
            case .failed(let msg): errorState(msg)
            case .loaded:          emptyState
            }
        } else {
            list
        }
    }

    // MARK: - List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BigHeader(
                    "Tasks",
                    subtitle: "\(store.activeCount) active · \(store.dueThisWeekCount) due this week"
                ) {
                    GlassPillButton(systemImage: "magnifyingglass") { showSearch = true }
                    GlassPillButton(systemImage: "plus") { showCreateTask = true }
                }

                filterRail

                if case .loaded(isRefreshing: true) = store.state {
                    refreshStatusLine
                } else if let message = store.lastRefreshError {
                    refreshErrorLine(message)
                }

                group("Active",               items: filteredActive)
                group("Recently completed",   items: filteredDone)

                Color.clear.frame(height: 120)
            }
            .padding(.top, 4)
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $showSearch) {
            searchSheet
        }
        .confirmationDialog("Create task", isPresented: $showCreateTask, titleVisibility: .visible) {
            Button("Create manually") {}
            Button("Extract from meeting") {}
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Task creation options")
        }
    }

    private var refreshStatusLine: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(CBColors.muted)
            Text("Refreshing tasks")
                .font(.system(size: 12))
                .foregroundStyle(CBColors.muted)
        }
        .padding(.horizontal, 18)
    }

    private func refreshErrorLine(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .lineLimit(2)
        }
        .foregroundStyle(CBColors.warning)
        .padding(.horizontal, 18)
    }

    private var filteredActive: [ExternalTask] {
        filterTasks(store.active)
    }

    private var filteredDone: [ExternalTask] {
        filterTasks(store.done)
    }

    private func filterTasks(_ items: [ExternalTask]) -> [ExternalTask] {
        guard !searchQuery.isEmpty else { return items }
        let query = searchQuery.lowercased()
        return items.filter {
            $0.title.lowercased().contains(query) ||
            $0.externalKey.lowercased().contains(query) ||
            ($0.assigneeName?.lowercased().contains(query) ?? false)
        }
    }

    private var searchSheet: some View {
        NavigationStack {
            ZStack {
                CBColors.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17))
                            .foregroundStyle(CBColors.muted)
                        TextField("Search tasks…", text: $searchQuery)
                            .font(.system(size: 17))
                            .foregroundStyle(.white)
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 20))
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
                        VStack(alignment: .leading, spacing: 14) {
                            group("Active", items: filteredActive)
                            group("Recently completed", items: filteredDone)
                            if filteredActive.isEmpty && filteredDone.isEmpty {
                                Text("No tasks found")
                                    .font(.system(size: 15))
                                    .foregroundStyle(CBColors.muted)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .padding(.top, 60)
                            }
                            Color.clear.frame(height: 120)
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var filterRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TasksFilter.allCases) { f in
                    Button {
                        store.filter = f
                    } label: {
                        Text(f.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(store.filter == f ? .white : CBColors.mutedStrong)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(store.filter == f ? Color.white.opacity(0.08) : .clear)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14)
                                            .strokeBorder(
                                                store.filter == f
                                                    ? Color.white.opacity(0.12)
                                                    : CBColors.hair,
                                                lineWidth: 0.5
                                            )
                                    )
                            )
                    }
                    .buttonStyle(.cbPress(scale: 0.96, pressedOpacity: 0.86))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func group(_ title: String, items: [ExternalTask]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(title.uppercased())
                        .font(.system(size: 12, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(CBColors.mutedStrong)
                    Text("· \(items.count)")
                        .font(.system(size: 12))
                        .foregroundStyle(CBColors.muted)
                }
                .padding(.horizontal, 20)

                VStack(spacing: 8) {
                    ForEach(items) { t in
                        Button { path.append(t) } label: {
                            TaskRowView(task: t)
                        }
                        .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - State views

    private var loadingPlaceholder: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.regular).tint(CBColors.accent)
            Text("Loading tasks…")
                .font(.system(size: 13))
                .foregroundStyle(CBColors.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 32))
                .foregroundStyle(CBColors.muted)
            Text("All clear")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text("New tasks from meetings land here automatically.")
                .font(.system(size: 13))
                .foregroundStyle(CBColors.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundStyle(CBColors.warning)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(CBColors.fgSoft)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button(isMissingTaskIntegrationMessage(message) ? "Open integrations" : "Try again") {
                if isMissingTaskIntegrationMessage(message) {
                    onSettingsTap()
                } else {
                    Task { await store.refresh() }
                }
            }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(CBColors.accent, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func isMissingTaskIntegrationMessage(_ message: String) -> Bool {
        message == TasksStore.missingTaskIntegrationMessage
    }
}

// MARK: - Row

struct TaskRowView: View {
    let task: ExternalTask

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusPuck(status: cbStatusFor(task.status))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(task.externalKey)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(CBColors.muted)
                    priorityChip
                }
                Text(task.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                    .multilineTextAlignment(.leading)
                    .strikethrough(task.isComplete)
                    .opacity(task.isComplete ? 0.5 : 1)

                metaRow
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.02))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                )
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var metaRow: some View {
        HStack(spacing: 8) {
            if let assignee = task.assigneeName, !assignee.isEmpty {
                Avatar(name: assignee, size: 18, seed: assignee.unicodeScalars.first.map { Int($0.value) % 6 } ?? 0)
                Text(assignee)
                    .font(.system(size: 11))
                    .foregroundStyle(CBColors.mutedStrong)
            }
            if task.dueDate != nil {
                Text("·").foregroundStyle(CBColors.muted)
                Text(dueLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(task.isOverdue ? Color(hex: 0xfca5a5) : CBColors.muted)
            }
            if let meeting = task.sourceMeetingTitle {
                Text("·").foregroundStyle(CBColors.muted)
                HStack(spacing: 3) {
                    Image(systemName: "video")
                        .font(.system(size: 9))
                    Text(meeting.count > 18 ? String(meeting.prefix(18)) + "…" : meeting)
                        .font(.system(size: 11))
                }
                .foregroundStyle(CBColors.muted)
            }
        }
    }

    private var dueLabel: String {
        guard let dueDate = task.dueDate else { return "" }
        let f = DateFormatter(); f.dateFormat = "MMM d"
        return (task.isOverdue ? "Overdue · " : "Due ") + f.string(from: dueDate)
    }

    @ViewBuilder
    private var priorityChip: some View {
        switch task.priority {
        case .urgent: Chip("URGENT", tint: .record)
        case .high:   Chip("HIGH",   tint: .muted)
        case .medium: Chip("MEDIUM", tint: .muted)
        case .low:    Chip("LOW",    tint: .muted)
        case .none:   EmptyView()
        }
    }

    private func cbStatusFor(_ status: NormalizedTaskStatus) -> CBTaskStatus {
        switch status {
        case .todo, .backlog, .cancelled: return .todo
        case .inProgress: return .inProgress
        case .inReview:   return .inReview
        case .done:       return .done
        }
    }
}
