import SwiftUI
import DesignSystem
import Chat
import Networking

public struct TaskDetailScreen: View {
    let initialTask: ExternalTask
    let store: TasksStore
    let chatClient: ChatClient?

    @Environment(\.dismiss) private var dismiss
    @State private var showStatusPicker = false
    @State private var showEditMenu = false
    @State private var showMoreMenu = false
    @State private var showingChat = false
    @State private var actionAlert: TaskActionAlert?
    @State private var insight: String?
    @State private var isLoadingInsight = false
    @State private var isUpdating = false

    private struct TaskActionAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    public init(task: ExternalTask, store: TasksStore, chatClient: ChatClient? = nil) {
        self.initialTask = task
        self.store = store
        self.chatClient = chatClient
    }

    /// Live read from the store so optimistic updates reflect immediately.
    private var task: ExternalTask {
        store.all.first { $0.id == initialTask.id } ?? initialTask
    }

    public var body: some View {
        ZStack {
            CBColors.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        factRows
                        descriptionSection
                        insightSection
                        Color.clear.frame(height: 120)
                    }
                }
            }
            aiDockPill
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await loadInsight()
            #if DEBUG
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_TASK_CHAT"] == "1" {
                showingChat = true
            }
            #endif
        }
        .confirmationDialog("Change status", isPresented: $showStatusPicker, titleVisibility: .visible) {
            ForEach(NormalizedTaskStatus.allCases, id: \.self) { status in
                Button(status.label) {
                    Task { await updateStatus(status) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(item: $actionAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .sheet(isPresented: $showingChat) {
            if let chatClient {
                ScopedChatSheet(
                    session: ChatSession.taskSession(
                        client: chatClient,
                        taskId: task.id,
                        taskTitle: task.title,
                        providerType: task.providerType.rawValue,
                        externalKey: task.externalKey,
                        description: task.description,
                        insight: insight,
                        sourceMeetingTitle: task.sourceMeetingTitle
                    ),
                    title: "Ask about this task",
                    subtitle: "\(task.externalKey) · \(task.title)",
                    onDismiss: { showingChat = false }
                )
                .presentationDetents([.fraction(0.82)])
                .presentationDragIndicator(.hidden)
                .presentationBackground(.clear)
            }
        }
    }

    // MARK: - Sections

    private var topBar: some View {
        HStack {
            GlassPillButton(systemImage: "chevron.left") { dismiss() }
            Spacer()
            HStack(spacing: 8) {
                GlassPillButton(systemImage: "pencil") { showEditMenu = true }
                GlassPillButton(systemImage: "ellipsis") { showMoreMenu = true }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .confirmationDialog("Edit", isPresented: $showEditMenu, titleVisibility: .visible) {
            Button("Status") { showStatusPicker = true }
            Button("Assignee") {
                actionAlert = .init(
                    title: "Managed in \(task.providerType.displayName)",
                    message: "Assignee changes should be made in the connected task tracker."
                )
            }
            Button("Due date") {
                actionAlert = .init(
                    title: "Managed in \(task.providerType.displayName)",
                    message: "Due date changes should be made in the connected task tracker."
                )
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Options", isPresented: $showMoreMenu, titleVisibility: .visible) {
            if let link = URL(string: task.externalUrl), !task.externalUrl.isEmpty {
                ShareLink(item: link) {
                    Text("Share")
                }
            } else {
                Button("Share") {
                    actionAlert = .init(title: "No share link", message: "This task does not have a shareable external URL.")
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(task.externalKey)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(CBColors.muted)
                priorityChip
            }
            Text(task.title)
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(.white)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private var factRows: some View {
        GlassSurface(radius: 18) {
            VStack(spacing: 0) {
                factRow(label: "Status", trailing: {
                    Button { showStatusPicker = true } label: {
                        HStack(spacing: 6) {
                            StatusPuck(status: cbStatusFor(task.status), size: 14)
                            Text(task.status.label)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CBColors.fg)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(CBColors.muted)
                        }
                    }
                    .buttonStyle(.cbPress(scale: 0.96, pressedOpacity: 0.86))
                })
                divider
                factRow(label: "Assignee", trailing: {
                    if let name = task.assigneeName {
                        HStack(spacing: 6) {
                            Avatar(name: name, size: 18, seed: 2)
                            Text(name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CBColors.fg)
                        }
                    } else {
                        Text("—")
                            .font(.system(size: 13))
                            .foregroundStyle(CBColors.muted)
                    }
                })
                divider
                factRow(label: "Due", trailing: {
                    Text(dueLabel)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(task.isOverdue ? Color(hex: 0xfca5a5) : CBColors.fg)
                })
                divider
                factRow(label: "From meeting", trailing: {
                    Text(task.sourceMeetingTitle ?? "—")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CBColors.fg)
                        .lineLimit(1)
                })
                divider
                factRow(label: "Provider", trailing: {
                    Text(task.providerType.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CBColors.fg)
                })
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func factRow<Trailing: View>(label: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .tracking(0.1)
                .foregroundStyle(CBColors.muted)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var divider: some View {
        Rectangle().fill(CBColors.hair).frame(height: 0.5)
    }

    private var dueLabel: String {
        guard let d = task.dueDate else { return "—" }
        let f = DateFormatter(); f.dateFormat = "EEE, MMM d"
        return f.string(from: d)
    }

    @ViewBuilder
    private var descriptionSection: some View {
        if let description = task.description, !description.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("DESCRIPTION")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(CBColors.mutedStrong)
                Text(description)
                    .font(.system(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                    .lineSpacing(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
        }
    }

    private var insightSection: some View {
        GlassSurface(radius: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                        .foregroundStyle(CBColors.muted)
                    Text("INSIGHT")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(CBColors.muted)
                }
                if isLoadingInsight {
                    ProgressView()
                        .tint(CBColors.accent)
                        .scaleEffect(0.8)
                } else {
                    Text(insight ?? fallbackInsight)
                        .font(.system(size: 13.5))
                        .foregroundStyle(CBColors.fg)
                        .lineSpacing(4)
                }
            }
            .padding(14)
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
    }

    private var fallbackInsight: String {
        if task.isOverdue { return "This task is overdue. Consider unblocking it or adjusting the due date." }
        if task.status == .inProgress { return "In progress — check in with \(task.assigneeName ?? "the assignee") before standup." }
        return "AI insights will appear here once the task has more context."
    }

    private func loadInsight() async {
        isLoadingInsight = true
        defer { isLoadingInsight = false }
        do {
            insight = try await store.api.insight(id: task.id, providerType: task.providerType)
        } catch {
            // Silently fall back to deterministic placeholder on error.
        }
    }

    private func updateStatus(_ status: NormalizedTaskStatus) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await store.updateStatus(task, to: status)
        } catch {
            actionAlert = .init(title: "Status update failed", message: UserFacingError.message(for: error))
        }
    }

    private var aiDockPill: some View {
        VStack {
            Spacer()
            Button { showingChat = true } label: {
                GlassSurface(radius: CBRadius.xl) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14))
                            .foregroundStyle(CBColors.mutedStrong)
                        Text("Ask about this task…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(CBColors.muted)
                        Spacer()
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(CBColors.accent, in: Circle())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .shadow(color: .black.opacity(0.55), radius: 24, y: 16)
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
