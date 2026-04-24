import SwiftUI
import DesignSystem
import Networking
import Chat
import Realtime
import OSLog

private let detailLog = Logger(subsystem: "com.collabute.mobile", category: "MeetingDetail")

public struct MeetingDetailScreen: View {
    let initialMeeting: MeetingListItem
    let store: MeetingsStore
    let chatClient: ChatClient?
    let notificationCenter: CBNotificationCenter?

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab
    @State private var detail: MeetingDetail?
    @State private var transcript: MeetingTranscriptResponse?
    @State private var errorMessage: String?
    @State private var showingChat = false
    @State private var showMoreMenu = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var toast: String?
    @State private var isLoadingAction = false
    @State private var pollTask: Task<Void, Never>?

    enum Tab: String, CaseIterable, Identifiable {
        case summary, transcript, tasks
        var id: String { rawValue }
        var label: String {
            switch self {
            case .summary: return "Summary"
            case .transcript: return "Transcript"
            case .tasks: return "Tasks"
            }
        }
    }

    public init(
        meeting: MeetingListItem,
        store: MeetingsStore,
        chatClient: ChatClient? = nil,
        notificationCenter: CBNotificationCenter? = nil
    ) {
        self.initialMeeting = meeting
        self.store = store
        self.chatClient = chatClient
        self.notificationCenter = notificationCenter
        // When jumping straight in from a recording that just ended, the
        // transcript is the most useful tab — summary/title don't exist yet.
        // For completed meetings, default to summary as before.
        _tab = State(initialValue: meeting.status == .processing ? .transcript : .summary)
    }

    private var isProcessing: Bool {
        // Either the placeholder we navigated in with, or a slower backend
        // still finalizing — both render skeletons while we wait.
        meeting.status == .processing || meeting.status == .inProgress
    }

    /// Live read from the store so list-level updates reflect immediately.
    private var meeting: MeetingListItem {
        store.meetingById(initialMeeting.id) ?? initialMeeting
    }

    public var body: some View {
        ZStack {
            CBColors.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                header
                tabBar
                bodyView
            }
            aiDockPill
            toastOverlay
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await loadDetail()
            // While the backend is still processing, also poll in case the WS
            // push doesn't reach us (background, dropped socket, etc).
            startPollingWhileProcessing()
            #if DEBUG
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_MEETING_CHAT"] == "1" {
                showingChat = true
            }
            #endif
        }
        .task(id: tab) {
            if tab == .transcript, transcript == nil { await loadTranscript() }
        }
        // The store reflects WS-driven status changes. When THIS meeting
        // flips from processing → completed (or anything else), refetch
        // detail + transcript so the skeletons can swap to real content.
        // Don't stop polling unconditionally at .completed — transcript
        // may still be flushing on the backend side even after status flips.
        .onChange(of: meeting.status) { oldStatus, newStatus in
            guard oldStatus != newStatus else { return }
            detailLog.info("status change \(oldStatus.rawValue, privacy: .public) → \(newStatus.rawValue, privacy: .public)")
            Task {
                await loadDetail()
                await loadTranscript()
                if shouldKeepPolling {
                    startPollingWhileProcessing()
                } else {
                    pollTask?.cancel(); pollTask = nil
                }
            }
        }
        .onAppear {
            // Tell the notification center we're on this meeting so incoming
            // meeting:ready / share:ready pushes for this ID don't toast over
            // us — we're already showing the content they'd announce.
            notificationCenter?.activeMeetingId = meeting.id
        }
        .onDisappear {
            pollTask?.cancel(); pollTask = nil
            if notificationCenter?.activeMeetingId == meeting.id {
                notificationCenter?.activeMeetingId = nil
            }
        }
        .sheet(isPresented: $showingChat) {
            if let chatClient {
                ScopedChatSheet(
                    session: ChatSession.meetingSession(
                        client: chatClient,
                        meetingId: meeting.id,
                        meetingTitle: meeting.displayTitle
                    ),
                    title: "Ask about this meeting",
                    subtitle: meeting.displayTitle,
                    attachChipLabel: nil,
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
                ShareLink(item: shareText) {
                    GlassPillButton(systemImage: "square.and.arrow.up") {}
                }
                GlassPillButton(systemImage: "ellipsis") { showMoreMenu = true }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .confirmationDialog("Options", isPresented: $showMoreMenu, titleVisibility: .visible) {
            Button("Regenerate summary") { Task { await regenerateSummary() } }
            Button("Rename") {
                renameText = meeting.displayTitle
                showRenameAlert = true
            }
            Button("Delete", role: .destructive) { showDeleteConfirm = true }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename meeting", isPresented: $showRenameAlert) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await renameMeeting() } }
        } message: {
            Text("Update the meeting title.")
        }
        .confirmationDialog("Delete meeting?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await deleteMeeting() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone. Transcripts and tasks extracted from this meeting will remain in your external task tracker.")
        }
    }

    private var shareText: String {
        "\(meeting.displayTitle) – Collabute Meeting"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(meeting.status == .completed ? CBColors.success : CBColors.warning)
                    .frame(width: 6, height: 6)
                Text(meeting.status == .completed ? "READY" : "PROCESSING")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(CBColors.muted)
            }
            // Skeleton placeholder for the title until the backend generates one.
            // Once `meeting.title` is non-nil, swap to real text with a fade.
            Group {
                if let title = meeting.title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .transition(.opacity)
                } else {
                    SkeletonBlock(height: 28, cornerRadius: 6)
                        .frame(maxWidth: 240)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: meeting.title)

            HStack(alignment: .center, spacing: 12) {
                AvatarStack(
                    names: (meeting.participantsPreview ?? []).compactMap(\.displayName),
                    max: 4, size: 24
                )
                Text("·").foregroundStyle(CBColors.muted)
                Text("\(meeting.startDateForGrouping.formatted(date: .omitted, time: .shortened)) · \(durationLabel)")
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var durationLabel: String {
        guard let start = meeting.actualStart, let end = meeting.actualEnd else { return "—" }
        let mins = Int(end.timeIntervalSince(start) / 60)
        return mins < 60 ? "\(mins)m" : "\(mins / 60)h \(mins % 60)m"
    }

    private var tabBar: some View {
        HStack(spacing: 20) {
            ForEach(Tab.allCases) { t in
                tabButton(t)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .overlay(alignment: .bottom) {
            Rectangle().fill(CBColors.hair).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private func tabButton(_ t: Tab) -> some View {
        Button {
            tab = t
        } label: {
            HStack(spacing: 6) {
                Text(t.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tab == t ? .white : CBColors.muted)
                if t == .tasks && meeting.taskCount > 0 {
                    Text("\(meeting.taskCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tab == t ? .white : CBColors.mutedStrong)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(tab == t ? CBColors.accent : Color.white.opacity(0.08))
                        )
                }
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                if tab == t {
                    Rectangle()
                        .fill(CBColors.accent)
                        .frame(height: 2)
                        .offset(y: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var bodyView: some View {
        ScrollView {
            VStack(spacing: 14) {
                switch tab {
                case .summary:    summaryView.padding(.top, 14)
                case .transcript: transcriptView.padding(.top, 14)
                case .tasks:      tasksView.padding(.top, 14)
                }
                Color.clear.frame(height: 120)
            }
        }
    }

    // MARK: - Body sections

    private var summaryView: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassSurface(radius: CBRadius.l) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12))
                            .foregroundStyle(CBColors.muted)
                        Text("SUMMARY")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(CBColors.muted)
                        Spacer()
                        if isProcessing && detail?.brief == nil {
                            Text("Generating…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(CBColors.warning)
                        }
                    }
                    Group {
                        if let brief = detail?.brief, !brief.isEmpty {
                            // Backend emits markdown — parse it with
                            // AttributedString so **bold**, *italic*,
                            // bullet lists, and links render properly.
                            // Fallback to plain text on malformed input.
                            Text(briefAttributed(brief))
                                .font(.system(size: 14.5))
                                .foregroundStyle(CBColors.fg)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                SkeletonBlock(height: 14, cornerRadius: 4)
                                SkeletonBlock(height: 14, cornerRadius: 4).frame(maxWidth: .infinity)
                                SkeletonBlock(height: 14, cornerRadius: 4).frame(maxWidth: 220)
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.35), value: detail?.brief)
                }
                .padding(16)
            }
            if let error = errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.warning)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var transcriptView: some View {
        if let transcript, !transcript.segments.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(transcript.segments) { segment in
                    transcriptRow(segment)
                }
            }
            .padding(.horizontal, 16)
            .transition(.opacity)
        } else if !isProcessing && transcript != nil {
            // Completed meeting that genuinely has no speech segments
            // (short/silent recording, mic muted, etc). Distinct from the
            // still-processing state below.
            VStack(spacing: 10) {
                Image(systemName: "mic.slash")
                    .font(.system(size: 26))
                    .foregroundStyle(CBColors.muted)
                Text("No speech detected")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                Text("The meeting finished without any transcribed audio.")
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            .transition(.opacity)
        } else {
            // Skeleton rows while we wait for the backend to flush segments.
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<3, id: \.self) { _ in transcriptSkeletonRow }
                HStack(spacing: 6) {
                    ProgressView().tint(CBColors.muted).controlSize(.small)
                    Text("Listening for the latest segments…")
                        .font(.system(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .transition(.opacity)
        }
    }

    private var transcriptSkeletonRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(Color.white.opacity(0.06))
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(height: 12, cornerRadius: 3).frame(maxWidth: 90)
                SkeletonBlock(height: 13, cornerRadius: 4)
                SkeletonBlock(height: 13, cornerRadius: 4).frame(maxWidth: 200)
            }
        }
    }

    private func transcriptRow(_ segment: TranscriptSegmentResponse) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(
                name: segment.speakerLabel ?? "?",
                size: 32,
                seed: (segment.speakerLabel?.hashValue ?? 0)
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(segment.speakerLabel ?? "Unknown")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(timestamp(segment.startTime))
                        .font(.system(size: 10))
                        .foregroundStyle(CBColors.muted)
                }
                Text(segment.text)
                    .font(.system(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                    .lineSpacing(4)
            }
        }
    }

    /// Parse the backend's markdown summary. `.inlineOnlyPreservingWhitespace`
    /// renders inline markers (**bold**, *italic*, `code`, [links](...))
    /// while preserving paragraph breaks and list indentation exactly as the
    /// model emitted them. Falls back to the raw string if the markdown is
    /// malformed — avoids a hard crash on exotic characters.
    private func briefAttributed(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: markdown, options: options) {
            return parsed
        }
        return AttributedString(markdown)
    }

    private func timestamp(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private var tasksView: some View {
        VStack(spacing: 14) {
            if meeting.taskCount == 0 {
                Text("No tasks captured from this meeting.")
                    .font(.system(size: 13))
                    .foregroundStyle(CBColors.muted)
                    .padding(.top, 20)
            } else {
                Text("\(meeting.taskCount) task\(meeting.taskCount == 1 ? "" : "s") extracted")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(CBColors.mutedStrong)
                    .padding(.top, 20)
                Text("Tasks are managed in your connected task tracker (Linear, Jira, etc). Open the desktop app to review and assign them.")
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - AI dock pill

    private var aiDockPill: some View {
        VStack {
            Spacer()
            Button { showingChat = true } label: {
                GlassSurface(radius: CBRadius.xl) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14))
                            .foregroundStyle(CBColors.mutedStrong)
                        Text("Ask about this meeting…")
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
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .shadow(color: .black.opacity(0.55), radius: 24, y: 16)
        }
    }

    // MARK: - Loading

    private var toastOverlay: some View {
        VStack {
            Spacer()
            if let toast {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(CBColors.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                    .padding(.bottom, 100)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        Task {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            self.toast = nil
                        }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast)
    }

    private func loadDetail() async {
        do {
            let fetched = try await store.api.detail(id: meeting.id)
            detailLog.info("loadDetail ok id=\(meeting.id, privacy: .public) status=\(fetched.status.rawValue, privacy: .public) briefLen=\(fetched.brief?.count ?? 0)")
            withAnimation(.easeInOut(duration: 0.35)) { detail = fetched }
            errorMessage = nil
        } catch {
            let apiErr = (error as? APIError) ?? .transport(String(describing: error))
            detailLog.warning("loadDetail failed id=\(meeting.id, privacy: .public) err=\(apiErr.userMessage, privacy: .public)")
            // While processing, a 404 is expected (meeting not yet finalized);
            // don't surface it as an error toast.
            if isProcessing && apiErr.isNotFound { return }
            errorMessage = apiErr.userMessage
        }
    }

    private func loadTranscript() async {
        do {
            let fetched = try await store.api.transcript(id: meeting.id)
            detailLog.info("loadTranscript ok id=\(meeting.id, privacy: .public) segments=\(fetched.segments.count) chars=\(fetched.fullText.count)")
            withAnimation(.easeInOut(duration: 0.3)) { transcript = fetched }
        } catch {
            let apiErr = (error as? APIError) ?? .transport(String(describing: error))
            detailLog.warning("loadTranscript failed id=\(meeting.id, privacy: .public) err=\(apiErr.userMessage, privacy: .public)")
            // While processing, transcript may genuinely not exist yet —
            // skeleton stays. Not an error from the user's POV.
        }
    }

    /// True while something content-wise is still being filled in — used to
    /// decide whether to keep polling. Covers three cases:
    /// 1. Backend status still PROCESSING or IN_PROGRESS
    /// 2. No transcript fetched yet, or fetched but empty
    /// 3. No summary yet
    private var shouldKeepPolling: Bool {
        if isProcessing { return true }
        if (transcript?.segments.isEmpty ?? true) { return true }
        if (detail?.brief ?? "").isEmpty { return true }
        return false
    }

    /// Keeps polling the detail + transcript endpoints every 5 s until
    /// content is fully loaded, capped at 5 minutes. The realtime WS push
    /// is the fast path, but polling is the safety net for dropped sockets
    /// or race conditions where status flips before transcript lands.
    private func startPollingWhileProcessing() {
        pollTask?.cancel()
        guard shouldKeepPolling else { return }
        pollTask = Task { [weak store] in
            var attempts = 0
            while !Task.isCancelled, attempts < 60 {  // 5 min cap at 5 s cadence
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                guard let store else { return }
                attempts += 1
                detailLog.debug("poll #\(attempts) id=\(meeting.id, privacy: .public)")

                await loadDetail()
                // Always retry transcript while it's empty — backend may
                // report status=COMPLETED with segments still flushing.
                if transcript?.segments.isEmpty ?? true {
                    await loadTranscript()
                }
                await store.refresh()

                if !shouldKeepPolling {
                    detailLog.info("poll done — content loaded after \(attempts) attempts")
                    return
                }
            }
            detailLog.warning("poll cap reached — giving up waiting for content")
        }
    }

    private func regenerateSummary() async {
        isLoadingAction = true
        defer { isLoadingAction = false }
        do {
            try await store.api.regenerateSummary(id: meeting.id)
            toast = "Regenerating summary…"
            await loadDetail()
        } catch {
            toast = (error as? APIError)?.userMessage ?? "Failed to regenerate"
        }
    }

    private func renameMeeting() async {
        let newTitle = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTitle.isEmpty, newTitle != meeting.displayTitle else { return }
        isLoadingAction = true
        defer { isLoadingAction = false }
        do {
            _ = try await store.api.update(id: meeting.id, body: .init(title: newTitle))
            toast = "Meeting renamed"
            await loadDetail()
            await store.refresh()
        } catch {
            toast = (error as? APIError)?.userMessage ?? "Failed to rename"
        }
    }

    private func deleteMeeting() async {
        isLoadingAction = true
        defer { isLoadingAction = false }
        do {
            try await store.api.delete(id: meeting.id)
            toast = "Meeting deleted"
            await store.refresh()
            dismiss()
        } catch {
            toast = (error as? APIError)?.userMessage ?? "Failed to delete"
        }
    }
}
