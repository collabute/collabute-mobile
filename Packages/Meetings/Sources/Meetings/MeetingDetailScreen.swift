import Chat
import DesignSystem
import Networking
import Realtime
import SwiftUI

/// A meeting, at parity with desktop's meeting detail: Overview (the brief,
/// written live, smart actions, the trail), Notes (prep report and your notes)
/// and Transcript (speaker blocks in desktop's colours), with sharing.
public struct MeetingDetailScreen: View {
    private let initialMeeting: MeetingListItem
    private let store: MeetingsStore
    private let notificationCenter: CBNotificationCenter?
    private let currentUserFirstName: String?
    /// Set when the screen is the detail column beside the meetings list, where
    /// there is nothing to go back to: no Back button, and closing clears the
    /// selection instead.
    private let onClose: (() -> Void)?
    @State private var detailStore: MeetingDetailStore
    @State private var chat: ChatConversation?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case notes = "Notes"
        case chat = "Chat"
        case transcript = "Transcript"
        var id: String { rawValue }
    }

    @State private var tab: Tab
    @State private var focusSegmentId: String?
    @State private var showShare = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var wasInBackground = false
    @Environment(\.scenePhase) private var scenePhase

    public init(
        meeting: MeetingListItem,
        store: MeetingsStore,
        chatClient: ChatClient? = nil,
        chatAPI: ChatAPI? = nil,
        notificationCenter: CBNotificationCenter? = nil,
        currentUserFirstName: String? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.onClose = onClose
        self.initialMeeting = meeting
        self.store = store
        self.notificationCenter = notificationCenter
        self.currentUserFirstName = currentUserFirstName
        _detailStore = State(initialValue: MeetingDetailStore(meetingId: meeting.id, api: store.api, currentUserFirstName: currentUserFirstName))
        if let chatClient, let chatAPI {
            _chat = State(initialValue: ChatConversation(scope: .meeting(id: meeting.id), client: chatClient, api: chatAPI))
        }
        // Straight from a recording, the transcript is what exists first.
        var initialTab: Tab = meeting.status == .processing ? .transcript : (meeting.status == .scheduled ? .notes : .overview)
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["CB_DEV_MEETING_TAB"], let t = Tab(rawValue: raw.capitalized) { initialTab = t }
        #endif
        _tab = State(initialValue: initialTab)
    }

    // MARK: - Derived state

    private var meeting: MeetingListItem { store.meetingById(initialMeeting.id) ?? initialMeeting }
    private var detail: MeetingDetail? { detailStore.detail }
    private var status: MeetingStatus { detail?.status ?? meeting.status }
    private var access: MeetingViewerAccess? { detail?.viewerAccess ?? meeting.viewerAccess }
    private var overviewStream: MeetingOverviewStreamState? { notificationCenter?.overviewStreams[meeting.id] }

    private var brief: String? {
        if let streamed = overviewStream?.text, !streamed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return streamed
        }
        return detail?.brief
    }

    private var tabs: [Tab] {
        let all = status == .scheduled ? [Tab.notes, .chat, .transcript] : Tab.allCases
        return chat == nil ? all.filter { $0 != .chat } : all
    }

    private var isMeetingRoom: Bool { (detail?.mode ?? meeting.mode) == .meetingRoom }

    private var actionsBySegment: [String: [DetectedAction]] {
        Dictionary(grouping: detailStore.pendingActions.filter { $0.span.segmentId != nil }, by: { $0.span.segmentId! })
    }

    // MARK: - Body

    public var body: some View {
        VStack(spacing: 0) {
            if detailStore.isGone {
                goneState
            } else if tab == .chat, let chat {
                // The chat scrolls on its own, with the composer pinned below it.
                // Keep the title in the navigation bar so a long meeting name
                // never pushes the composer offscreen when the keyboard opens.
                tabBar.cbReadableWidth()
                MeetingChatView(conversation: chat)
                    .cbReadableWidth()
                    .onAppear { chat.meetingContext = brief }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: CBSpacing.m) {
                        header
                        tabBar
                        content.padding(.top, CBSpacing.s)
                    }
                    .padding(.bottom, CBSpacing.xl)
                    .cbReadableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationTitle(tab == .chat ? (detail?.title ?? meeting.displayTitle) : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar { meetingToolbar }
        .overlay(alignment: .bottom) { noticeBanner }
        .task {
            notificationCenter?.activeMeetingId = meeting.id
            await detailStore.load()
            if let detail { store.applyDetailSnapshot(detail) }
        }
        .onDisappear {
            detailStore.stop()
            if notificationCenter?.activeMeetingId == meeting.id { notificationCenter?.activeMeetingId = nil }
        }
        .onChange(of: overviewStream?.isStreaming) { _, streaming in
            if streaming == true, tab == .transcript, detailStore.transcriptLayout.blocks.isEmpty { tab = .overview }
            if streaming == false { Task { await detailStore.loadDetail(); await detailStore.loadActions() } }
        }
        .onChange(of: meeting.status) { _, _ in Task { await detailStore.load() } }
        // The socket is closed in the background: whatever changed meanwhile
        // (the brief, the transcript) is only picked up by a reload.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                wasInBackground = true
            case .active where wasInBackground:
                wasInBackground = false
                Task { await detailStore.load() }
            default:
                break
            }
        }
        .onChange(of: detailStore.isGone) { _, gone in
            if gone { store.removeMeeting(id: meeting.id) }
        }
        .onChange(of: detailStore.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
        .sheet(isPresented: $showShare) {
            MeetingShareSheet(meetingId: meeting.id, title: detail?.title ?? meeting.displayTitle, api: store.api)
                .presentationDetents([.medium, .large])
                .presentationBackground(CBColors.bg)
        }
        .alert("Rename meeting", isPresented: $showRename) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await rename() } }
        }
        .confirmationDialog("Delete this meeting?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await detailStore.delete() {
                        store.removeMeeting(id: meeting.id)
                        close()
                    }
                }
            }
        } message: {
            Text("The recording, transcript and notes are removed for everyone.")
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    // MARK: - Top bar

    @ToolbarContentBuilder
    private var meetingToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if access?.canShare ?? true, brief != nil, !detailStore.isGone {
                Button("Share", systemImage: "square.and.arrow.up") { showShare = true }
            }
            Menu {
                Button { renameText = detail?.title ?? meeting.title ?? ""; showRename = true } label: {
                    Label("Rename", systemImage: "pencil")
                }
                if access?.canRegenerateSummary ?? true, status == .completed || status == .transcriptReady {
                    Button { Task { await detailStore.regenerateSummary() } } label: {
                        Label("Regenerate summary", systemImage: "arrow.clockwise")
                    }
                }
                if access?.canDelete ?? (access?.kind ?? "participant" == "participant") {
                    Button(role: .destructive) { showDeleteConfirm = true } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .disabled(detailStore.isGone)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            if let title = detail?.title ?? meeting.title {
                Text(title)
                    .font(.cbDisplay(size: 28, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(CBColors.fg)
                    .multilineTextAlignment(CBMarkdown.isRightToLeft(title) ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: CBMarkdown.isRightToLeft(title) ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            } else {
                SkeletonBlock(height: 26, cornerRadius: 6).frame(maxWidth: 240)
                    .accessibilityLabel("Loading title")
            }
            if isMeetingRoom {
                Text("Meeting Room")
                    .font(.cb(size: 12, weight: .medium))
                    .foregroundStyle(CBColors.mutedStrong)
                    .padding(.horizontal, CBSpacing.m)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(CBColors.hairStrong, lineWidth: 1))
                    .accessibilityLabel("Meeting Room")
                    .accessibilityHint(MeetingMode.roomExplanation)
            }
            Text(metaLine)
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.muted)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: CBSpacing.s))
                : AnyLayout(HStackLayout(spacing: CBSpacing.s))
            layout {
                let names = (detail?.participants.map(\.displayName) ?? meeting.participantsPreview?.compactMap { $0.displayName ?? $0.email } ?? [])
                if !names.isEmpty {
                    AvatarStack(names: names, max: 4, size: 22)
                    Text(names.count == 1 ? names[0] : "\(names.count) people")
                        .font(.cb(size: 12)).foregroundStyle(CBColors.mutedStrong)
                }
                if let quality = detail?.qualityScore { qualityPill(quality) }
                if status == .inProgress { pill("Live now", color: CBColors.record) }
                if status == .processing { pill("Processing", color: CBColors.muted) }
                if status == .failed { pill("Couldn't process", color: CBColors.destructive) }
            }
            if let sharedBy = access?.sharedBy, access?.kind != "participant" {
                Text("Shared by \(sharedBy.label)").font(.cb(size: 12)).foregroundStyle(CBColors.muted)
            }
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.top, CBSpacing.s)
    }

    private var metaLine: String {
        let start = detail?.actualStart ?? meeting.actualStart ?? detail?.scheduledStart ?? meeting.scheduledStart ?? meeting.createdAt
        var parts = [start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), start.formatted(.dateTime.hour().minute())]
        if let s = detail?.actualStart ?? meeting.actualStart, let e = detail?.actualEnd ?? meeting.actualEnd, e > s {
            let minutes = Int(e.timeIntervalSince(s) / 60)
            parts.append(minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(max(minutes, 1)) min")
        }
        if let words = detailStore.transcript?.wordCount, words > 0 { parts.append("\(words.formatted()) words") }
        return parts.joined(separator: " · ")
    }

    private func qualityPill(_ score: String) -> some View {
        switch score {
        case "productive": return pill("Productive", color: CBColors.success)
        case "moderate": return pill("Moderate", color: CBColors.warning)
        default: return pill("Needs attention", color: CBTones.rose)
        }
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.cb(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, CBSpacing.s)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    // MARK: - Tabs

    private var tabBar: some View {
        ViewThatFits(in: .horizontal) {
            tabButtons
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    tabButtons
                }
                .onChange(of: tab, initial: true) { _, selected in
                    proxy.scrollTo(selected, anchor: .center)
                }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(CBColors.hair).frame(height: 0.5) }
    }

    private var tabButtons: some View {
        HStack(spacing: CBSpacing.s) {
            ForEach(tabs) { t in
                Button { withAnimation(CBMotion.fast) { tab = t } } label: {
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Text(t.rawValue)
                            if t == .overview, !detailStore.pendingActions.isEmpty {
                                Text("\(detailStore.pendingActions.count)")
                                    .font(.cb(size: 10, weight: .bold))
                                    .foregroundStyle(CBColors.onAccent)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(CBColors.accent, in: Capsule())
                            }
                        }
                        .font(.cb(size: 14, weight: tab == t ? .semibold : .medium))
                        .foregroundStyle(tab == t ? CBColors.fg : CBColors.muted)
                        .lineLimit(1)
                        .fixedSize()
                        Rectangle()
                            .fill(tab == t ? CBColors.fg : Color.clear)
                            .frame(height: 1.5)
                    }
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(t)
                .accessibilityLabel(t == .overview && !detailStore.pendingActions.isEmpty
                    ? "\(t.rawValue), \(detailStore.pendingActions.count) suggested actions"
                    : t.rawValue)
                .accessibilityAddTraits(tab == t ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.horizontal, CBSpacing.page)
    }

    @ViewBuilder
    private var content: some View {
        if let error = detailStore.loadError, detail == nil {
            VStack(spacing: CBSpacing.m) {
                Text(error).font(.cb(size: 14)).foregroundStyle(CBColors.muted).multilineTextAlignment(.center)
                Button("Try again") { Task { await detailStore.load() } }
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, CBSpacing.xxl)
        } else {
            switch tab {
            case .overview:
                MeetingOverviewView(
                    brief: brief,
                    isStreaming: overviewStream?.isStreaming == true,
                    streamError: overviewStream?.errorMessage,
                    isProcessing: status == .processing || status == .transcriptReady,
                    isLive: status == .inProgress,
                    canRegenerate: access?.canRegenerateSummary ?? true,
                    isRegenerating: detailStore.isRegenerating,
                    actions: detailStore.shownActions,
                    busyActionIds: detailStore.busyActionIds,
                    trail: detailStore.trail,
                    qualitySignals: detail?.qualitySignals ?? [],
                    onRegenerate: { Task { await detailStore.regenerateSummary() } },
                    onApprove: { action in Task { await detailStore.approve(action) } },
                    onDismiss: { action in Task { await detailStore.dismiss(action) } },
                    onQuoteTap: { action in
                        focusSegmentId = action.span.segmentId
                        withAnimation(CBMotion.fast) { tab = .transcript }
                    }
                )
            case .notes:
                MeetingNotesView(store: detailStore)
            case .chat:
                EmptyView()
            case .transcript:
                MeetingTranscriptView(
                    layout: detailStore.transcriptLayout,
                    meetingStart: detail?.actualStart ?? meeting.actualStart ?? detail?.createdAt,
                    durationSeconds: detailStore.transcript?.durationSeconds,
                    fallbackText: detailStore.transcript?.fullText,
                    state: detailStore.transcriptState,
                    isLive: status == .inProgress,
                    isMeetingRoom: isMeetingRoom,
                    actionsBySegment: actionsBySegment,
                    focusSegmentId: $focusSegmentId,
                    onAsk: { block in
                        Task {
                            if let action = await detailStore.detect(text: block.text, segmentId: block.segmentIds.first, startTime: block.startTime) {
                                detailStore.notice = "Suggested: \(action.proposal.title)"
                                withAnimation(CBMotion.fast) { tab = .overview }
                            }
                        }
                    },
                    onActionTap: { _ in withAnimation(CBMotion.fast) { tab = .overview } },
                    onRetry: { Task { await detailStore.loadTranscript() } }
                )
            }
        }
    }

    private var goneState: some View {
        VStack(spacing: CBSpacing.m) {
            Spacer()
            Image(systemName: "trash.slash").font(.cb(size: 28)).foregroundStyle(CBColors.muted)
            Text("This meeting isn't available")
                .font(.cb(size: 16, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text("It was deleted, or it's no longer shared with you.")
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.muted)
                .multilineTextAlignment(.center)
            Button("Back to meetings") { close() }
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.accent)
                .frame(minHeight: 44)
            Spacer()
        }
        .padding(.horizontal, CBSpacing.page)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Notice

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = detailStore.notice {
            Text(notice)
                .font(.cb(size: 13, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .padding(.horizontal, CBSpacing.l)
                .padding(.vertical, CBSpacing.m)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, CBSpacing.page)
                .padding(.bottom, CBSpacing.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation { detailStore.notice = nil }
                }
        }
    }

    private func rename() async {
        let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            _ = try await store.api.update(id: meeting.id, body: .init(title: String(title.prefix(200))))
            await detailStore.loadDetail()
            if let detail = detailStore.detail { store.applyDetailSnapshot(detail) }
        } catch {
            detailStore.notice = UserFacingError.message(for: error)
        }
    }
}
