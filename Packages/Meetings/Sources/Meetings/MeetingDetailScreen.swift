import SwiftUI
import NaturalLanguage
import DesignSystem
import Networking
import Chat
import Realtime
import OSLog

private let detailLog = Logger(subsystem: "com.collabute.mobile", category: "MeetingDetail")
private let detailContentInset: CGFloat = 16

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
    @State private var actionNotice: MeetingActionNotice?
    @State private var actionAlert: MeetingActionAlert?
    @State private var isLoadingAction = false
    @State private var pollTask: Task<Void, Never>?

    private struct MeetingActionNotice: Identifiable, Equatable {
        enum Kind { case progress, success }

        let id = UUID()
        let title: String
        let message: String
        let kind: Kind
    }

    private struct MeetingActionAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    enum Tab: String, CaseIterable, Identifiable {
        case summary, transcript, tasks
        var id: String { rawValue }
        var label: String {
            switch self {
            case .summary: return "Overview"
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
        // transcript is visible first. The overview stream switches this tab
        // back to Overview as soon as the first backend event arrives.
        _tab = State(initialValue: meeting.status == .processing ? .transcript : .summary)
    }

    private var isProcessing: Bool {
        // Backend is still accepting/finalizing stop. TRANSCRIPT_READY is no
        // longer a blocking processing state; transcript should be visible then.
        meeting.status == .processing || meeting.status == .inProgress
    }

    private var isTranscriptReady: Bool {
        meeting.status == .transcriptReady || meeting.status == .completed
    }

    /// Live read from the store so list-level updates reflect immediately.
    private var meeting: MeetingListItem {
        store.meetingById(initialMeeting.id) ?? initialMeeting
    }

    private var overviewState: MeetingOverviewStreamState? {
        notificationCenter?.overviewStreams[meeting.id]
    }

    private var displayBrief: String? {
        let streamed = overviewState?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let streamed, !streamed.isEmpty {
            return overviewState?.text
        }
        let saved = detail?.brief?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved, !saved.isEmpty {
            return detail?.brief
        }
        return nil
    }

    private var isOverviewStreaming: Bool {
        overviewState?.isStreaming == true
    }

    public var body: some View {
        ZStack {
            CBColors.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                    .padding(.top, 8)
                if let actionNotice {
                    actionNoticeBanner(actionNotice)
                }
                header
                tabBar
                bodyView
            }
            aiDockPill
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
        // The store reflects WS-driven status changes. TRANSCRIPT_READY means
        // transcript should be visible now; COMPLETED is only the final
        // background-job terminal state.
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
        .onChange(of: overviewState?.isStreaming) { _, isStreaming in
            guard isStreaming == true else { return }
            withAnimation(CBMotion.fast) {
                tab = .summary
            }
        }
        .onChange(of: overviewState?.title) { _, title in
            guard title != nil else { return }
            Task {
                await loadDetail()
                await store.refresh()
            }
        }
        .onChange(of: overviewState?.errorMessage) { _, message in
            guard let message else { return }
            errorMessage = message
        }
        .onAppear {
            // Tell the notification center we're on this meeting so incoming
            // meeting:ready / share:ready pushes for this ID don't announce over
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
                let fullTranscript = transcript?.fullText
                ScopedChatSheet(
                    session: ChatSession.meetingSession(
                        client: chatClient,
                        meetingId: meeting.id,
                        meetingTitle: meeting.displayTitle,
                        brief: displayBrief,
                        transcriptExcerpt: meetingTranscriptExcerpt(from: fullTranscript),
                        transcriptTotalLength: fullTranscript?.count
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
        .alert(item: $actionAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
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
        .confirmationDialog("Options", isPresented: $showMoreMenu, titleVisibility: .visible) {
            Button("Regenerate overview") { Task { await regenerateSummary() } }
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
                    .fill(headerStatusColor)
                    .frame(width: 6, height: 6)
                Text(headerStatusLabel)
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
            .animation(CBMotion.settle, value: meeting.title)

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
        .padding(.horizontal, detailContentInset)
        .padding(.top, 14)
    }

    private var headerStatusLabel: String {
        switch meeting.status {
        case .completed: return "Completed"
        case .transcriptReady: return "Transcript ready"
        case .processing: return "Processing"
        case .inProgress: return "Live"
        case .scheduled: return "Scheduled"
        case .failed: return "Failed"
        }
    }

    private var headerStatusColor: Color {
        switch meeting.status {
        case .completed: return CBColors.success
        case .transcriptReady: return CBColors.accent
        case .processing, .scheduled: return CBColors.warning
        case .inProgress: return CBColors.record
        case .failed: return CBColors.record
        }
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
        .padding(.horizontal, detailContentInset)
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
        .buttonStyle(.cbPress(scale: 0.97, pressedOpacity: 0.88))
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
                        Text("OVERVIEW")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(CBColors.muted)
                        Spacer()
                        if isOverviewStreaming {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .tint(CBColors.accent)
                                    .controlSize(.small)
                                Text("Streaming…")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(CBColors.accent)
                            }
                        } else if (isProcessing || isTranscriptReady) && displayBrief == nil {
                            Text("Generating…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(CBColors.warning)
                        }
                    }
                    Group {
                        if let brief = displayBrief, !brief.isEmpty {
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
                    .animation(CBMotion.fast, value: displayBrief)
                }
                .padding(16)
            }
            if let overviewError = overviewState?.errorMessage {
                Text(overviewError)
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.warning)
                    .padding(.horizontal, 4)
            }
            if let error = errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.warning)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, detailContentInset)
    }

    @ViewBuilder
    private var transcriptView: some View {
        if let transcript, !transcript.segments.isEmpty {
            let turns = Self.sentenceTurns(from: Self.groupTurns(transcript.segments))
            VStack(alignment: .leading, spacing: 18) {
                ForEach(turns) { turn in
                    transcriptTurnBubble(turn)
                }
            }
            .padding(.horizontal, detailContentInset)
            .transition(.opacity)
        } else if let transcript, !transcript.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Backend returned a transcript with no speaker segments
            // (meeting-room mode emits one fullText blob, where each line is
            // formatted "[HH:MM:SS] Speaker: text"). Try to parse those lines
            // back into turns so the bubble layout still works; if the format
            // doesn't match, fall back to plain paragraphs.
            if let turns = Self.parseFullTextTurns(transcript.fullText) {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Self.sentenceTurns(from: turns)) { turn in
                        transcriptTurnBubble(turn)
                    }
                }
                .padding(.horizontal, detailContentInset)
                .transition(.opacity)
            } else {
                transcriptFullTextView(transcript.fullText)
            }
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
                    Text(isTranscriptReady ? "Loading transcript…" : "Listening for the latest segments…")
                        .font(.system(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, detailContentInset)
            .transition(.opacity)
        }
    }

    private func transcriptFullTextView(_ text: String) -> some View {
        let paragraphs = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, detailContentInset)
        .transition(.opacity)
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

    /// One conversational turn = consecutive segments by the same speaker
    /// merged into a single chat bubble. Avoids the "one row per utterance"
    /// fragmentation where short fragments ("Hi.", "My name is", "Fergus")
    /// each get their own avatar+timestamp row.
    struct TranscriptTurn: Identifiable {
        let id: String
        let speakerLabel: String?
        let startTime: Double
        let endTime: Double
        let text: String
    }

    /// Parse a fullText blob whose lines look like
    /// `[12:43:26] Speaker: text` back into grouped turns. Returns nil if
    /// fewer than ~75% of non-empty lines match the expected format —
    /// callers should then fall back to plain paragraph rendering.
    static func parseFullTextTurns(_ text: String) -> [TranscriptTurn]? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        struct Parsed { let time: Double; let speaker: String; let text: String }
        var parsed: [Parsed] = []
        for line in lines {
            guard let p = parseTimestampedLine(line) else { continue }
            parsed.append(Parsed(time: p.time, speaker: p.speaker, text: p.text))
        }
        // Require most lines to match — otherwise the blob isn't really in
        // the timestamped format and we shouldn't mangle it.
        guard parsed.count * 4 >= lines.count * 3 else { return nil }

        let baseline = parsed.first?.time ?? 0
        var turns: [TranscriptTurn] = []
        for (idx, p) in parsed.enumerated() {
            // No real endTime in fullText format — use the next line's
            // start as a duration proxy, falling back to a 2 s estimate
            // for the final line.
            let nextStart = idx + 1 < parsed.count ? parsed[idx + 1].time : p.time + 2
            if let last = turns.last, last.speakerLabel == p.speaker {
                turns.removeLast()
                turns.append(TranscriptTurn(
                    id: last.id,
                    speakerLabel: last.speakerLabel,
                    startTime: last.startTime,
                    endTime: nextStart - baseline,
                    text: last.text + " " + p.text
                ))
            } else {
                turns.append(TranscriptTurn(
                    id: "ft-\(idx)",
                    speakerLabel: p.speaker,
                    startTime: p.time - baseline,
                    endTime: nextStart - baseline,
                    text: p.text
                ))
            }
        }
        return turns
    }

    private static func parseTimestampedLine(_ line: String) -> (time: Double, speaker: String, text: String)? {
        guard line.hasPrefix("["),
              let close = line.firstIndex(of: "]") else { return nil }
        let timeSlice = line[line.index(after: line.startIndex)..<close]
        let parts = timeSlice.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else { return nil }
        let total = h * 3600 + m * 60 + s

        let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let speaker = rest[..<colon].trimmingCharacters(in: .whitespaces)
        let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !speaker.isEmpty, !text.isEmpty else { return nil }
        return (total, speaker, text)
    }

    static func groupTurns(_ segments: [TranscriptSegmentResponse]) -> [TranscriptTurn] {
        var turns: [TranscriptTurn] = []
        for segment in segments {
            let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let last = turns.last, last.speakerLabel == segment.speakerLabel {
                turns.removeLast()
                turns.append(TranscriptTurn(
                    id: last.id,
                    speakerLabel: last.speakerLabel,
                    startTime: last.startTime,
                    endTime: max(last.endTime, segment.endTime),
                    text: last.text + " " + trimmed
                ))
            } else {
                turns.append(TranscriptTurn(
                    id: segment.id,
                    speakerLabel: segment.speakerLabel,
                    startTime: segment.startTime,
                    endTime: segment.endTime,
                    text: trimmed
                ))
            }
        }
        return turns
    }

    /// Split display turns into sentence-sized bubbles so long monologues stay
    /// scannable. We keep grouping before this step so partial ASR fragments
    /// can still combine into complete sentences.
    static func sentenceTurns(from turns: [TranscriptTurn]) -> [TranscriptTurn] {
        turns.flatMap { turn -> [TranscriptTurn] in
            let sentences = splitIntoSentences(turn.text)
            guard sentences.count > 1 else { return [turn] }

            let duration = max(0, turn.endTime - turn.startTime)
            let totalCharacters = max(sentences.reduce(0) { $0 + $1.count }, 1)
            var elapsed: Double = 0

            return sentences.enumerated().map { index, sentence in
                let fraction = Double(sentence.count) / Double(totalCharacters)
                let sentenceStart = turn.startTime + elapsed
                let sentenceDuration = index == sentences.count - 1
                    ? max(0, duration - elapsed)
                    : duration * fraction
                elapsed += sentenceDuration

                return TranscriptTurn(
                    id: "\(turn.id)-sentence-\(index)",
                    speakerLabel: turn.speakerLabel,
                    startTime: sentenceStart,
                    endTime: sentenceStart + sentenceDuration,
                    text: sentence
                )
            }
        }
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed

        var sentences: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let sentence = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }

        if sentences.count > 1 { return sentences }
        return manuallySplitSentences(trimmed)
    }

    private static func manuallySplitSentences(_ text: String) -> [String] {
        let terminalPunctuation = CharacterSet(charactersIn: ".!?。！？")
        var sentences: [String] = []
        var start = text.startIndex
        var index = text.startIndex

        while index < text.endIndex {
            let scalar = text[index].unicodeScalars.first
            let next = text.index(after: index)
            if let scalar, terminalPunctuation.contains(scalar) {
                let sentence = String(text[start..<next]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty { sentences.append(sentence) }
                start = next
            }
            index = next
        }

        let remainder = String(text[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty { sentences.append(remainder) }
        return sentences.isEmpty ? [text] : sentences
    }

    private func transcriptTurnBubble(_ turn: TranscriptTurn) -> some View {
        let duration = max(0, turn.endTime - turn.startTime)
        return HStack(alignment: .top, spacing: 10) {
            Avatar(
                name: turn.speakerLabel ?? "?",
                size: 32,
                seed: (turn.speakerLabel?.hashValue ?? 0)
            )
            GlassSurface(radius: CBRadius.l) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(turn.speakerLabel ?? "Unknown")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(timestamp(turn.startTime))
                            .font(.system(size: 10))
                            .foregroundStyle(CBColors.muted)
                            .monospacedDigit()
                        Spacer(minLength: 8)
                        if duration >= 1 {
                            Text(durationLabel(duration))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(CBColors.muted)
                                .monospacedDigit()
                        }
                    }
                    Text(turn.text)
                        .font(.system(size: 14))
                        .foregroundStyle(CBColors.fgSoft)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private func durationLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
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
        .padding(.horizontal, detailContentInset)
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
            .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .shadow(color: .black.opacity(0.55), radius: 24, y: 16)
        }
    }

    // MARK: - Loading

    private func actionNoticeBanner(_ notice: MeetingActionNotice) -> some View {
        HStack(spacing: 10) {
            if notice.kind == .progress {
                ProgressView()
                    .controlSize(.small)
                    .tint(CBColors.accent)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.success)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                Text(notice.message)
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CBColors.card.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(CBColors.hair, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func loadDetail() async {
        do {
            let fetched = try await store.api.detail(id: meeting.id)
            detailLog.info("loadDetail ok id=\(meeting.id, privacy: .public) status=\(fetched.status.rawValue, privacy: .public) briefLen=\(fetched.brief?.count ?? 0)")
            store.applyDetailSnapshot(fetched)
            withAnimation(CBMotion.settle) { detail = fetched }
            errorMessage = nil
        } catch {
            let apiErr = (error as? APIError) ?? .transport(String(describing: error))
            detailLog.warning("loadDetail failed id=\(meeting.id, privacy: .public) err=\(apiErr.diagnosticMessage, privacy: .private)")
            // While processing, a 404 is expected (meeting not yet finalized);
            // don't surface it as an error.
            if isProcessing && apiErr.isNotFound { return }
            errorMessage = apiErr.userMessage
        }
    }

    private func loadTranscript() async {
        do {
            let fetched = try await store.api.transcript(id: meeting.id)
            detailLog.info("loadTranscript ok id=\(meeting.id, privacy: .public) segments=\(fetched.segments.count) chars=\(fetched.fullText.count)")
            withAnimation(CBMotion.settle) { transcript = fetched }
        } catch {
            let apiErr = (error as? APIError) ?? .transport(String(describing: error))
            detailLog.warning("loadTranscript failed id=\(meeting.id, privacy: .public) err=\(apiErr.diagnosticMessage, privacy: .private)")
            // While processing, transcript may genuinely not exist yet —
            // skeleton stays. Not an error from the user's POV.
        }
    }

    /// True while something content-wise is still being filled in — used to
    /// decide whether to keep polling. Covers three cases:
    /// 1. Backend status still PROCESSING or IN_PROGRESS
    /// 2. No transcript fetched yet, or fetched but empty
    /// 3. No saved or streamed overview yet
    private var shouldKeepPolling: Bool {
        if isProcessing { return true }
        if transcriptIsEmpty { return true }
        if displayBrief == nil, !isOverviewStreaming { return true }
        return false
    }

    /// A transcript counts as loaded if either segments or fullText has content.
    /// Meeting-room mode returns fullText only, so checking segments alone keeps
    /// the poller running forever for those meetings.
    private var transcriptIsEmpty: Bool {
        guard let transcript else { return true }
        if !transcript.segments.isEmpty { return false }
        return transcript.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                // report TRANSCRIPT_READY before the HTTP transcript endpoint
                // is available on this device.
                if transcriptIsEmpty {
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
            withAnimation(CBMotion.notice) {
                actionNotice = .init(
                    title: "Regenerating overview",
                    message: "We'll update this meeting as soon as the new overview is ready.",
                    kind: .progress
                )
            }
            await loadDetail()
        } catch {
            actionAlert = .init(title: "Regenerate failed", message: UserFacingError.message(for: error))
        }
    }

    private func renameMeeting() async {
        let newTitle = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTitle.isEmpty, newTitle != meeting.displayTitle else { return }
        isLoadingAction = true
        defer { isLoadingAction = false }
        do {
            _ = try await store.api.update(id: meeting.id, body: .init(title: newTitle))
            withAnimation(CBMotion.notice) {
                actionNotice = .init(title: "Meeting renamed", message: newTitle, kind: .success)
            }
            await loadDetail()
            await store.refresh()
        } catch {
            actionAlert = .init(title: "Rename failed", message: UserFacingError.message(for: error))
        }
    }

    private func deleteMeeting() async {
        isLoadingAction = true
        defer { isLoadingAction = false }
        do {
            try await store.api.delete(id: meeting.id)
            await store.refresh()
            dismiss()
        } catch {
            actionAlert = .init(title: "Delete failed", message: UserFacingError.message(for: error))
        }
    }
}
