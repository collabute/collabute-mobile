import Audio
import MeetingsCore
import SwiftUI
import WatchKit
import WatchSync

/// Root navigation shell for Collabute on Apple Watch:
/// - Page 0: Flow (voice dictation → cleaned text → iPhone & Universal Clipboard)
/// - Page 1: Record Meeting (ad-hoc, Today's calendar meetings, & iPhone remote)
/// - Page 2: Recent Meetings & Watch sync status
struct WatchRootView: View {
    enum Page: Int {
        case flow = 0
        case meetings = 1
        case recent = 2
    }

    @Bindable var session: WatchSessionManager
    @Bindable var flow: WatchFlowController
    @Bindable var recorder: WatchMeetingRecorder
    @Binding var selectedPage: Page

    @State private var activeSheet: ActiveSheet?
    @State private var pendingConsentAction: ConsentAction?

    private enum ActiveSheet: Identifiable {
        case flowHistory
        case voiceConsent
        var id: Self { self }
    }

    private enum ConsentAction {
        case startFlow
        case startMeeting(WatchUpcomingEvent?)
    }

    var body: some View {
        Group {
            if !session.isSignedIn {
                WatchSignedOutView(session: session)
            } else if recorder.state.isActive || isFinishedOrFailedRecording {
                WatchRecordingView(recorder: recorder)
            } else {
                TabView(selection: $selectedPage) {
                    WatchFlowView(
                        flow: flow,
                        isPhoneReachable: session.isPhoneReachable,
                        isSelected: selectedPage == .flow,
                        onOpenHistory: { activeSheet = .flowHistory }
                    )
                    .tag(Page.flow)

                    WatchMeetingsView(
                        session: session,
                        isSelected: selectedPage == .meetings,
                        onRecordQuick: { startMeeting(nil) },
                        onRecordEvent: { startMeeting($0) }
                    )
                    .tag(Page.meetings)

                    WatchRecentView(session: session)
                        .tag(Page.recent)
                }
                .tabViewStyle(.page)
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            flow.needsVoiceConsent = false
            recorder.needsVoiceConsent = false
        }) { sheet in
            switch sheet {
            case .flowHistory:
                WatchFlowHistorySheet(flow: flow)
            case .voiceConsent:
                WatchVoiceConsentSheet(
                    onAllow: {
                        VoiceConsent.shared.grant()
                        flow.needsVoiceConsent = false
                        recorder.needsVoiceConsent = false
                        activeSheet = nil
                        let next = pendingConsentAction
                        pendingConsentAction = nil
                        switch next {
                        case .startFlow:
                            Task { await flow.start(autoStop: true) }
                        case .startMeeting(let event):
                            Task { await recorder.start(event: event) }
                        case .none:
                            break
                        }
                    },
                    onDecline: {
                        flow.needsVoiceConsent = false
                        recorder.needsVoiceConsent = false
                        pendingConsentAction = nil
                        activeSheet = nil
                    }
                )
            }
        }
        .onChange(of: flow.needsVoiceConsent) { _, needed in
            if needed {
                pendingConsentAction = .startFlow
                activeSheet = .voiceConsent
            }
        }
        .onChange(of: recorder.needsVoiceConsent) { _, needed in
            if needed {
                if pendingConsentAction == nil { pendingConsentAction = .startMeeting(nil) }
                activeSheet = .voiceConsent
            }
        }
    }

    private var isFinishedOrFailedRecording: Bool {
        switch recorder.state {
        case .finished, .failed: return true
        default: return false
        }
    }

    private func startMeeting(_ event: WatchUpcomingEvent?) {
        if !VoiceConsent.shared.isGranted {
            pendingConsentAction = .startMeeting(event)
            recorder.needsVoiceConsent = true
            return
        }
        Task { await recorder.start(event: event) }
    }
}

// MARK: - Page 1: Flow (Voice → Clipboard)

private struct WatchFlowView: View {
    @Bindable var flow: WatchFlowController
    let isPhoneReachable: Bool
    let isSelected: Bool
    let onOpenHistory: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Button {
                        Task { await flow.toggle(autoStop: true) }
                    } label: {
                        WatchAudioOrb(mode: orbMode, level: Double(flow.level))
                    }
                    .buttonStyle(.plain)
                    .modifier(ConditionalPrimaryHandGesture(enabled: isSelected))
                    .accessibilityLabel(orbAccessibilityLabel)

                    statusSection

                    if !flow.liveText.isEmpty {
                        Text(flow.liveText)
                            .font(.system(size: 13, weight: .regular, design: .rounded))
                            .foregroundStyle(WatchColors.fg)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if case .copied(let text, _) = flow.phase {
                        Button {
                            Task {
                                await flow.recopy(WatchFlowEntry(id: UUID(), text: text, date: .now))
                            }
                        } label: {
                            Label("Copy Again", systemImage: "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(WatchColors.accent)
                    }

                    if !flow.history.isEmpty, !flow.phase.isActive {
                        Button(action: onOpenHistory) {
                            Label("Recent (\(flow.history.count))", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
            .navigationTitle("Flow")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch flow.phase {
        case .idle:
            VStack(spacing: 3) {
                Text("Tap to Dictate")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                Text(isPhoneReachable ? "Copies to iPhone & Mac" : "Queues for iPhone clipboard")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .multilineTextAlignment(.center)
            }
        case .starting:
            WatchStatusPill(title: "Connecting…", tint: WatchColors.accent)
        case .listening:
            VStack(spacing: 4) {
                WatchStatusPill(title: "Listening", tint: WatchColors.accent)
                if let startedAt = flow.startedAt {
                    Text(startedAt, style: .timer)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(WatchColors.muted)
                        .monospacedDigit()
                }
            }
        case .cleaning:
            WatchStatusPill(title: "Polishing…", tint: WatchColors.accent, dot: false, systemImage: "sparkles")
        case .copied(_, let copiedImmediately):
            WatchStatusPill(
                title: copiedImmediately ? "Copied to Clipboard" : "Sent to iPhone",
                tint: WatchColors.success,
                dot: false,
                systemImage: copiedImmediately ? "checkmark.circle.fill" : "iphone.and.arrow.forward"
            )
        case .failed(let message):
            VStack(spacing: 4) {
                WatchStatusPill(title: "Couldn't finish", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
                Text(message)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var orbMode: WatchAudioOrb.Mode {
        switch flow.phase {
        case .idle: return .idle
        case .starting, .cleaning: return .working
        case .listening: return .listening
        case .copied: return .copied
        case .failed: return .failed
        }
    }

    private var orbAccessibilityLabel: String {
        switch flow.phase {
        case .idle, .copied, .failed: return "Start Flow dictation"
        case .starting, .listening: return "Stop Flow dictation"
        case .cleaning: return "Polishing dictation"
        }
    }
}

private struct WatchFlowHistorySheet: View {
    @Bindable var flow: WatchFlowController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(flow.history) { entry in
                    Button {
                        Task {
                            await flow.recopy(entry)
                            dismiss()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.text)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                                .lineLimit(3)
                            HStack {
                                Text(entry.date.formatted(date: .omitted, time: .shortened))
                                Spacer()
                                Image(systemName: "doc.on.doc")
                            }
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(WatchColors.accent)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Dictations")
        }
    }
}

// MARK: - Page 2: Record Meetings

private struct WatchMeetingsView: View {
    @Bindable var session: WatchSessionManager
    let isSelected: Bool
    let onRecordQuick: () -> Void
    let onRecordEvent: (WatchUpcomingEvent) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let activePhone = session.activePhoneRecording {
                        phoneRecordingCard(activePhone)
                    }

                    Button(action: onRecordQuick) {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(WatchColors.record.opacity(0.22))
                                    .frame(width: 34, height: 34)
                                Circle()
                                    .fill(WatchColors.record)
                                    .frame(width: 14, height: 14)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Record Meeting")
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(WatchColors.fg)
                                Text("Live transcript & summary")
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(WatchColors.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(WatchColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(WatchColors.record.opacity(0.35), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .modifier(ConditionalPrimaryHandGesture(enabled: isSelected))

                    if !session.upcomingEvents.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("TODAY")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                                .padding(.horizontal, 4)

                            TimelineView(.everyMinute) { ctx in
                                ForEach(session.upcomingEvents.prefix(4)) { event in
                                    upcomingRow(event, now: ctx.date)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
            .navigationTitle("Meetings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func phoneRecordingCard(_ active: WatchActivePhoneRecording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WatchStatusPill(
                    title: active.isPaused ? "iPhone Paused" : "On iPhone",
                    tint: active.isPaused ? WatchColors.warning : WatchColors.record
                )
                Spacer()
                if !active.isPaused {
                    Text(active.startedAt, style: .timer)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(WatchColors.fg)
                        .monospacedDigit()
                }
            }
            Text(active.title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchColors.fg)
                .lineLimit(1)
            HStack(spacing: 8) {
                Button {
                    WKInterfaceDevice.current().play(.click)
                    session.sendPhoneRecordingCommand(active.isPaused ? .resumePhoneRecording : .pausePhoneRecording)
                } label: {
                    Image(systemName: active.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(WatchColors.accent)

                Button(role: .destructive) {
                    WKInterfaceDevice.current().play(.stop)
                    session.sendPhoneRecordingCommand(.stopPhoneRecording)
                } label: {
                    Image(systemName: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchColors.record)
            }
        }
        .padding(10)
        .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func upcomingRow(_ event: WatchUpcomingEvent, now: Date) -> some View {
        Button {
            onRecordEvent(event)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(WatchColors.fg)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if event.isHappening(at: now) {
                            Circle().fill(WatchColors.record).frame(width: 5, height: 5)
                            Text("Now").foregroundStyle(WatchColors.record)
                        } else {
                            Text(event.startTime.formatted(date: .omitted, time: .shortened))
                                .foregroundStyle(WatchColors.muted)
                            if let rel = relativeUntil(event.startTime, now: now) {
                                Text("· \(rel)").foregroundStyle(WatchColors.accent)
                            }
                        }
                    }
                    .font(.system(size: 10, design: .rounded))
                }
                Spacer(minLength: 4)
                Image(systemName: "record.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(WatchColors.record)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func relativeUntil(_ start: Date, now: Date) -> String? {
        let mins = Int(start.timeIntervalSince(now) / 60)
        guard mins > 0, mins < 24 * 60 else { return nil }
        return mins < 60 ? "in \(mins)m" : "in \(mins / 60)h"
    }
}

// MARK: - Active Watch Meeting Recorder (Full-Screen Studio + Always-On Display)

private struct WatchRecordingView: View {
    @Bindable var recorder: WatchMeetingRecorder
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        Group {
            switch recorder.state {
            case .finished(_, let title):
                finishedCard(title: title)
            case .failed(let message):
                failedCard(message: message)
            default:
                if isLuminanceReduced {
                    alwaysOnView
                } else {
                    activeRecordingView
                }
            }
        }
        .background(WatchColors.bg.ignoresSafeArea())
    }

    /// Clean, battery-friendly Always-On Display while wrist is down.
    private var alwaysOnView: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(recorder.state == .paused ? WatchColors.warning : WatchColors.record)
                    .frame(width: 8, height: 8)
                Text(recorder.state == .paused ? "PAUSED" : "RECORDING")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(Self.formatElapsed(Int(recorder.elapsed)))
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .foregroundStyle(WatchColors.fg.opacity(0.85))
                    .monospacedDigit()
            }
            Text(recorder.meetingTitle)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchColors.muted)
                .lineLimit(1)
        }
        .padding()
    }

    private var activeRecordingView: some View {
        ScrollView {
            VStack(spacing: 8) {
                statusPill

                Text(recorder.meetingTitle)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .lineLimit(1)

                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Self.formatElapsed(Int(recorder.elapsed)))
                        .font(.system(size: 30, weight: .semibold, design: .monospaced))
                        .foregroundStyle(WatchColors.fg)
                        .monospacedDigit()
                        .minimumScaleFactor(0.75)
                }

                WatchWaveformBars(
                    level: recorder.audioLevel,
                    isActive: recorder.state == .recording,
                    tint: recorder.state == .paused ? WatchColors.warning : WatchColors.record
                )

                // Live streaming transcript ticker on the wrist (last 2 lines)
                let recentLines = Array(recorder.transcript.lines.suffix(2))
                if !recentLines.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(recentLines) { line in
                            VStack(alignment: .leading, spacing: 1) {
                                if let speaker = line.speakerDisplayName ?? (line.speaker == "me" ? "You" : nil),
                                   !speaker.isEmpty {
                                    Text(speaker)
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(WatchColors.accent)
                                }
                                Text(line.text)
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(WatchColors.fg.opacity(line.id == recentLines.last?.id ? 0.95 : 0.65))
                                    .lineLimit(3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if recorder.state == .preparing {
                    Text("Connecting to Collabute…")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                } else if recorder.state == .stopping {
                    Text("Saving & summarizing…")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(WatchColors.accent)
                }

                controlsRow
                    .padding(.top, 2)

                if (recorder.state == .recording || recorder.state == .paused), recorder.elapsed < 10 {
                    Button(role: .destructive) {
                        recorder.stop(save: false)
                    } label: {
                        Text("Discard")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch recorder.state {
        case .preparing:
            WatchStatusPill(title: "Starting…", tint: WatchColors.accent)
        case .stopping:
            WatchStatusPill(title: "Saving…", tint: WatchColors.accent, dot: false, systemImage: "arrow.up.circle")
        case .paused:
            WatchStatusPill(title: "Paused", tint: WatchColors.warning, dot: false, systemImage: "pause.fill")
        default:
            switch recorder.delivery {
            case .live:
                WatchStatusPill(title: "Live", tint: WatchColors.record)
            case .connecting:
                WatchStatusPill(title: "Connecting", tint: WatchColors.muted)
            case .reconnecting(let held):
                WatchStatusPill(title: held >= 1 ? "Holding \(Int(held))s" : "Reconnecting", tint: WatchColors.warning, dot: false, systemImage: "wifi.exclamationmark")
            case .losingAudio:
                WatchStatusPill(title: "Losing audio", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
            case .notSaving:
                WatchStatusPill(title: "Not saving", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
            case .transcriptionOff:
                WatchStatusPill(title: "Recording", tint: WatchColors.record)
            }
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            if recorder.state == .preparing {
                Button("Cancel") {
                    recorder.stop(save: false)
                }
                .buttonStyle(.bordered)
                .tint(WatchColors.muted)
            } else if recorder.state == .stopping {
                ProgressView()
                    .tint(WatchColors.accent)
            } else {
                Button {
                    if recorder.state == .paused {
                        recorder.resume()
                    } else {
                        recorder.pause()
                    }
                } label: {
                    Image(systemName: recorder.state == .paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .tint(WatchColors.accent)
                .accessibilityLabel(recorder.state == .paused ? "Resume recording" : "Pause recording")

                Button {
                    recorder.stop(save: true)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchColors.record)
                .accessibilityLabel("End and save meeting")
            }
        }
    }

    private func finishedCard(title: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(WatchColors.success)
            Text("Meeting Saved")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchColors.fg)
            Text("\(title)\nSummary & tasks are on the way.")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(WatchColors.muted)
                .multilineTextAlignment(.center)
            Button("Done") {
                recorder.dismissFinished()
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchColors.accent)
            .foregroundStyle(WatchColors.onAccent)
        }
        .padding()
    }

    private func failedCard(message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundStyle(WatchColors.record)
            Text(message)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchColors.fg)
                .multilineTextAlignment(.center)
            Button("OK") {
                recorder.dismissFinished()
            }
            .buttonStyle(.bordered)
        }
        .padding()
    }

    private static func formatElapsed(_ total: Int) -> String {
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Page 3: Recent Meetings & Sync Status

private struct WatchRecentView: View {
    @Bindable var session: WatchSessionManager

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(session.isPhoneReachable ? WatchColors.success : WatchColors.warning)
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.userName ?? "Signed in")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                                .lineLimit(1)
                            Text(session.isPhoneReachable ? "iPhone connected" : "Standalone mode")
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                    }
                }

                Section("Recent") {
                    if session.recentMeetings.isEmpty {
                        Text(session.isLoadingMeetings ? "Loading…" : "No recent meetings yet")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                    } else {
                        ForEach(session.recentMeetings.prefix(8)) { meeting in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(meeting.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled meeting")
                                    .font(.system(size: 13, weight: .medium, design: .rounded))
                                    .foregroundStyle(WatchColors.fg)
                                    .lineLimit(2)
                                HStack(spacing: 5) {
                                    statusLabel(for: meeting.status)
                                    Spacer()
                                    Text(meeting.startDateForGrouping.formatted(date: .abbreviated, time: .shortened))
                                        .foregroundStyle(WatchColors.muted)
                                }
                                .font(.system(size: 10, design: .rounded))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Button {
                    Task {
                        await session.requestContextRefresh()
                        await session.refreshMeetings()
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                }
            }
            .navigationTitle("Collabute")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func statusLabel(for status: MeetingStatus) -> some View {
        switch status {
        case .inProgress:
            Text("Live").foregroundStyle(WatchColors.record)
        case .processing, .transcriptReady:
            Text("Writing notes…").foregroundStyle(WatchColors.accent)
        case .completed:
            Text("Ready").foregroundStyle(WatchColors.success)
        case .failed:
            Text("Failed").foregroundStyle(WatchColors.record)
        default:
            Text("Scheduled").foregroundStyle(WatchColors.muted)
        }
    }
}

// MARK: - Signed Out & Voice Consent

private struct WatchSignedOutView: View {
    @Bindable var session: WatchSessionManager
    @State private var isChecking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                WatchAudioOrb(mode: .idle, level: 0, size: 58)
                Text("Collabute")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                Text("Open Collabute on your iPhone to sign in. Your Watch connects automatically.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .multilineTextAlignment(.center)
                Button {
                    isChecking = true
                    Task {
                        await session.requestContextRefresh()
                        isChecking = false
                    }
                } label: {
                    if isChecking {
                        ProgressView()
                    } else {
                        Text("Sync Now")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchColors.accent)
                .foregroundStyle(WatchColors.onAccent)
            }
            .padding()
        }
    }
}

private struct WatchVoiceConsentSheet: View {
    let onAllow: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Voice Audio")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                Text("Flow and meeting recording send your audio to Collabute and its AI transcription providers to create clean text and meeting notes.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                Button("Allow", action: onAllow)
                    .buttonStyle(.borderedProminent)
                    .tint(WatchColors.accent)
                    .foregroundStyle(WatchColors.onAccent)
                Button("Not Now", role: .cancel, action: onDecline)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 6)
        }
    }
}

/// Attaches the Apple Watch Double-Tap primary action shortcut only to the
/// currently visible page so sibling `TabView` pages never register conflicting
/// primary hand-gesture targets.
private struct ConditionalPrimaryHandGesture: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}
