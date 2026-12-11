import Foundation
import MeetingsCore
import SwiftUI
import WatchKit
import WatchSync

/// Native Apple Watch detail screen for any Collabute meeting:
/// loads AI summary (`brief`), detected action items, and full speaker-labeled
/// transcript over HTTPS REST, with 1-tap copy to iPhone / Universal Clipboard.
struct WatchMeetingDetailView: View {
    let meetingId: String
    let initialTitle: String
    let initialStatus: MeetingStatus?
    let session: WatchSessionManager

    @State private var detail: MeetingDetail?
    @State private var transcript: MeetingTranscriptResponse?
    @State private var actions: [DetectedAction] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var copiedFeedback: String?

    init(meeting: MeetingListItem, session: WatchSessionManager) {
        self.meetingId = meeting.id
        self.initialTitle = meeting.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled meeting"
        self.initialStatus = meeting.status
        self.session = session
    }

    init(meetingId: String, title: String, session: WatchSessionManager) {
        self.meetingId = meetingId
        self.initialTitle = title.isEmpty ? "Meeting" : title
        self.initialStatus = nil
        self.session = session
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                headerCard

                if isLoading, detail == nil, transcript == nil {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(WatchColors.accent)
                        Text("Loading notes…")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                } else if let errorMessage, detail == nil, transcript == nil {
                    VStack(spacing: 8) {
                        Text(errorMessage)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                            .multilineTextAlignment(.center)
                        Button("Retry") {
                            Task { await load() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                } else {
                    if let summary = cleanedBrief, !summary.isEmpty {
                        sectionCard(title: "SUMMARY", icon: "sparkles", tint: WatchColors.accent) {
                            Text(summary)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if currentStatus == .processing || currentStatus == .transcriptReady {
                        sectionCard(title: "SUMMARY", icon: "sparkles", tint: WatchColors.accent) {
                            Text("Writing the summary…")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                    }

                    let shownActions = actions.filter(\.isShown)
                    if !shownActions.isEmpty {
                        sectionCard(title: "ACTIONS", icon: "checklist", tint: WatchColors.success) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(shownActions.prefix(8)) { action in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(action.proposal.title)
                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            .foregroundStyle(WatchColors.fg)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(action.intentLabel)
                                            .font(.system(size: 10, design: .rounded))
                                            .foregroundStyle(WatchColors.accent)
                                    }
                                    if action.id != shownActions.prefix(8).last?.id {
                                        Divider().overlay(WatchColors.stroke)
                                    }
                                }
                            }
                        }
                    }

                    transcriptSection

                    if let copyPayload = bestCopyText, !copyPayload.isEmpty {
                        Button {
                            Task { await copyToPhone(copyPayload) }
                        } label: {
                            Label(copiedFeedback ?? "Copy to iPhone", systemImage: copiedFeedback != nil ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(copiedFeedback != nil ? WatchColors.success : WatchColors.accent)
                    }

                    Button {
                        Task { await load() }
                    } label: {
                        Label(isLoading ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .navigationTitle("Meeting")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
            // A just-ended meeting is still being written up: keep it fresh
            // for a few minutes so the summary appears without a tap.
            var polls = 0
            while !Task.isCancelled, polls < 36, isPending {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                polls += 1
                await load()
            }
        }
    }

    // MARK: - Subviews

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(displayTitle)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchColors.fg)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                if let status = currentStatus {
                    statusPill(for: status)
                }
                if let date = detail?.actualStart ?? detail?.scheduledStart ?? detail?.createdAt {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                        .lineLimit(1)
                }
            }

            if let duration = durationText {
                Text(duration)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var transcriptSection: some View {
        if let segments = transcript?.segments, !segments.isEmpty {
            sectionCard(title: "TRANSCRIPT", icon: "text.alignleft", tint: WatchColors.fg) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(segments.prefix(40)) { seg in
                        VStack(alignment: .leading, spacing: 2) {
                            let speaker = seg.speakerDisplayName ?? seg.speakerLabel
                            if let speaker, !speaker.isEmpty {
                                Text(speaker)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(WatchColors.accent)
                            }
                            Text(seg.text)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(WatchColors.fg.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if segments.count > 40 {
                        Text("Open Collabute on iPhone to view all \(segments.count) lines.")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                    }
                }
            }
        } else if let fullText = transcript?.fullText, !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sectionCard(title: "TRANSCRIPT", icon: "text.alignleft", tint: WatchColors.fg) {
                Text(fullText)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(WatchColors.fg.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if !isLoading {
            sectionCard(title: "TRANSCRIPT", icon: "text.alignleft", tint: WatchColors.muted) {
                Text(currentStatus == .processing ? "Transcribing audio…" : "No transcript available for this meeting.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
            }
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
            }
            .foregroundStyle(tint)

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusPill(for status: MeetingStatus) -> some View {
        switch status {
        case .inProgress:
            return WatchStatusPill(title: "Live", tint: WatchColors.record)
        case .processing, .transcriptReady:
            return WatchStatusPill(title: "Processing", tint: WatchColors.accent, dot: false, systemImage: "sparkles")
        case .completed:
            return WatchStatusPill(title: "Ready", tint: WatchColors.success, dot: false, systemImage: "checkmark")
        case .failed:
            return WatchStatusPill(title: "Failed", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
        case .scheduled:
            return WatchStatusPill(title: "Scheduled", tint: WatchColors.muted, dot: false)
        }
    }

    // MARK: - Computed helpers

    private var displayTitle: String {
        if let title = detail?.title, !title.isEmpty { return title }
        return initialTitle
    }

    private var isPending: Bool {
        switch currentStatus {
        case .inProgress, .processing, .transcriptReady: return true
        default: return false
        }
    }

    private var currentStatus: MeetingStatus? {
        detail?.status ?? initialStatus
    }

    private var durationText: String? {
        let secs: Double?
        if let d = transcript?.durationSeconds, d > 0 {
            secs = d
        } else if let s = detail?.actualStart, let e = detail?.actualEnd, e > s {
            secs = e.timeIntervalSince(s)
        } else {
            secs = nil
        }
        guard let secs else { return nil }
        let total = Int(secs)
        if total < 60 { return "\(total)s" }
        let mins = total / 60
        let rem = total % 60
        return rem > 0 ? "\(mins)m \(rem)s" : "\(mins)m"
    }

    private var cleanedBrief: String? {
        guard let raw = detail?.brief?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        // Strip raw markdown heading hashes / bold markers for clean watchOS reading.
        return raw
            .replacingOccurrences(of: "### ", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
            .replacingOccurrences(of: "**", with: "")
    }

    private var bestCopyText: String? {
        if let brief = cleanedBrief, !brief.isEmpty { return brief }
        if let full = transcript?.fullText.trimmingCharacters(in: .whitespacesAndNewlines), !full.isEmpty {
            return full
        }
        let joined = transcript?.segments.map(\.text).joined(separator: " ") ?? ""
        return joined.isEmpty ? nil : joined
    }

    // MARK: - Data loading

    private func load() async {
        isLoading = true
        errorMessage = nil
        let api = session.meetingsAPI!

        async let detailResult = try? api.detail(id: meetingId)
        async let transcriptResult = try? api.transcript(id: meetingId)
        async let actionsResult = try? api.actions(meetingId: meetingId)

        let fetchedDetail = await detailResult
        let fetchedTranscript = await transcriptResult
        let fetchedActions = await actionsResult

        if let fetchedDetail { detail = fetchedDetail }
        if let fetchedTranscript { transcript = fetchedTranscript }
        if let fetchedActions { actions = fetchedActions.actions }

        if detail == nil && transcript == nil {
            errorMessage = "Couldn't load this meeting right now."
        }
        isLoading = false
    }

    private func copyToPhone(_ text: String) async {
        let outcome = await session.deliverFlowToClipboard(WatchFlowDelivery(text: text))
        WKInterfaceDevice.current().play(.success)
        copiedFeedback = switch outcome {
        case .copied: "Copied"
        case .waitingOnPhone: "Tap alert on iPhone"
        case .queued: "Sent to iPhone"
        }
        try? await Task.sleep(for: .seconds(outcome == .copied ? 2 : 3))
        copiedFeedback = nil
    }
}
