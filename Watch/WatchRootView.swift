import Audio
import MeetingsCore
import SwiftUI
import WatchKit
import WatchSync

/// Root navigation shell for Collabute on Apple Watch.
/// Uses a single root `NavigationStack` (native watchOS architecture — no
/// nested NavigationStacks inside horizontal pagers) and transitions cleanly
/// into full-screen active modes for Flow dictation and Meeting Recording.
struct WatchRootView: View {
    @Bindable var session: WatchSessionManager
    @Bindable var flow: WatchFlowController
    @Bindable var recorder: WatchMeetingRecorder

    @State private var showVoiceConsent = false
    @State private var pendingConsentAction: ConsentAction?
    @State private var navigationPath = NavigationPath()

    private enum ConsentAction {
        case startFlow
        case startMeeting(WatchUpcomingEvent?)
    }

    enum Destination: Hashable {
        case meeting(MeetingListItem)
        case meetingById(id: String, title: String)
        case flowHistory
    }

    var body: some View {
        Group {
            if !session.isSignedIn {
                WatchSignedOutView(session: session)
            } else if recorder.state.isActive || isFinishedOrFailedRecording {
                WatchRecordingView(
                    recorder: recorder,
                    onOpenMeeting: { id, title in
                        recorder.dismissFinished()
                        navigationPath.append(Destination.meetingById(id: id, title: title))
                    }
                )
            } else if flow.phase.isPresented {
                WatchFlowActiveView(
                    flow: flow,
                    isPhoneReachable: session.isPhoneReachable
                )
            } else {
                NavigationStack(path: $navigationPath) {
                    WatchHomeView(
                        session: session,
                        flow: flow,
                        onStartFlow: { startFlow() },
                        onRecordQuick: { startMeeting(nil) },
                        onRecordEvent: { startMeeting($0) }
                    )
                    .navigationDestination(for: Destination.self) { dest in
                        switch dest {
                        case .meeting(let item):
                            WatchMeetingDetailView(meeting: item, session: session)
                        case .meetingById(let id, let title):
                            WatchMeetingDetailView(meetingId: id, title: title, session: session)
                        case .flowHistory:
                            WatchFlowHistoryView(flow: flow)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showVoiceConsent, onDismiss: {
            flow.needsVoiceConsent = false
            recorder.needsVoiceConsent = false
        }) {
            WatchVoiceConsentSheet(
                onAllow: {
                    VoiceConsent.shared.grant()
                    flow.needsVoiceConsent = false
                    recorder.needsVoiceConsent = false
                    showVoiceConsent = false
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
                    showVoiceConsent = false
                }
            )
        }
        .onChange(of: flow.needsVoiceConsent) { _, needed in
            if needed {
                pendingConsentAction = .startFlow
                showVoiceConsent = true
            }
        }
        .onChange(of: recorder.needsVoiceConsent) { _, needed in
            if needed {
                if pendingConsentAction == nil { pendingConsentAction = .startMeeting(nil) }
                showVoiceConsent = true
            }
        }
    }

    private var isFinishedOrFailedRecording: Bool {
        switch recorder.state {
        case .finished, .failed: return true
        default: return false
        }
    }

    private func startFlow() {
        if !VoiceConsent.shared.isGranted {
            pendingConsentAction = .startFlow
            showVoiceConsent = true
            return
        }
        Task { await flow.start(autoStop: true) }
    }

    private func startMeeting(_ event: WatchUpcomingEvent?) {
        if !VoiceConsent.shared.isGranted {
            pendingConsentAction = .startMeeting(event)
            showVoiceConsent = true
            return
        }
        Task { await recorder.start(event: event) }
    }
}

// MARK: - Native Watch Home Screen

private struct WatchHomeView: View {
    @Bindable var session: WatchSessionManager
    @Bindable var flow: WatchFlowController
    let onStartFlow: () -> Void
    let onRecordQuick: () -> Void
    let onRecordEvent: (WatchUpcomingEvent) -> Void

    var body: some View {
        List {
            // Primary actions — immediately visible on launch with zero clipping.
            Section {
                Button(action: onStartFlow) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(WatchColors.accent)
                                .frame(width: 34, height: 34)
                            Image(systemName: "mic.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(WatchColors.onAccent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Flow")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                            Text("Voice to clipboard")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(WatchColors.surfaceElevated)
                )
                .handGestureShortcut(.primaryAction)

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
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                            Text("Live transcript & notes")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(WatchColors.surface)
                )
            }

            // Active iPhone recording remote controls (if recording on iPhone).
            if let activePhone = session.activePhoneRecording {
                Section("On iPhone") {
                    phoneRecordingCard(activePhone)
                }
            }

            // Upcoming calendar meetings today (1-tap record).
            if !session.upcomingEvents.isEmpty {
                Section("Today") {
                    ForEach(session.upcomingEvents.prefix(4)) { event in
                        Button {
                            onRecordEvent(event)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title)
                                        .font(.system(size: 13, weight: .medium, design: .rounded))
                                        .foregroundStyle(WatchColors.fg)
                                        .lineLimit(1)
                                    Text(event.startTime.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(event.isHappening(at: .now) ? WatchColors.record : WatchColors.muted)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "record.circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(WatchColors.record)
                            }
                        }
                    }
                }
            }

            // Recent meetings — every row opens WatchMeetingDetailView.
            Section("Recent Meetings") {
                if session.recentMeetings.isEmpty {
                    Text(session.isLoadingMeetings ? "Loading…" : "No meetings yet")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                } else {
                    ForEach(session.recentMeetings.prefix(10)) { meeting in
                        NavigationLink(value: WatchRootView.Destination.meeting(meeting)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(meeting.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled meeting")
                                    .font(.system(size: 13, weight: .medium, design: .rounded))
                                    .foregroundStyle(WatchColors.fg)
                                    .lineLimit(2)
                                HStack(spacing: 5) {
                                    statusLabel(for: meeting.status)
                                    Spacer(minLength: 4)
                                    Text(meeting.startDateForGrouping.formatted(date: .abbreviated, time: .shortened))
                                        .foregroundStyle(WatchColors.muted)
                                        .lineLimit(1)
                                }
                                .font(.system(size: 10, design: .rounded))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }

            // Past Flow dictations (1-tap re-copy).
            if !flow.history.isEmpty {
                Section("Flow") {
                    NavigationLink(value: WatchRootView.Destination.flowHistory) {
                        HStack {
                            Label("Recent Dictations", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 13, design: .rounded))
                            Spacer()
                            Text("\(flow.history.count)")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                    }
                }
            }

            // Account & manual sync footer.
            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(session.isPhoneReachable ? WatchColors.success : WatchColors.warning)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.userName ?? "Signed in")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchColors.fg)
                            .lineLimit(1)
                        Text(session.isPhoneReachable ? "iPhone connected" : "Standalone mode")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(WatchColors.muted)
                    }
                }

                Button {
                    Task {
                        await session.requestContextRefresh()
                        await session.refreshMeetings()
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                }
            }
        }
        .navigationTitle("Collabute")
    }

    private func phoneRecordingCard(_ active: WatchActivePhoneRecording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WatchStatusPill(
                    title: active.isPaused ? "Paused" : "Recording",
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
        .padding(.vertical, 4)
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

// MARK: - Full-Screen Flow Dictation

private struct WatchFlowActiveView: View {
    @Bindable var flow: WatchFlowController
    let isPhoneReachable: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                statusBadge

                Button {
                    Task {
                        if flow.phase == .listening {
                            await flow.stop()
                        } else if !flow.phase.isActive {
                            await flow.start(autoStop: true)
                        }
                    }
                } label: {
                    WatchAudioOrb(mode: orbMode, level: Double(flow.level), size: 64)
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .accessibilityLabel(flow.phase == .listening ? "Stop and copy dictation" : "Dictate again")

                if flow.phase == .listening {
                    WatchWaveformBars(level: Double(flow.level), isActive: true, tint: WatchColors.accent)

                    if let startedAt = flow.startedAt {
                        Text(startedAt, style: .timer)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(WatchColors.fg)
                            .monospacedDigit()
                    }

                    Button {
                        Task { await flow.stop() }
                    } label: {
                        Text("Done Speaking")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WatchColors.accent)
                    .foregroundStyle(WatchColors.onAccent)

                    Button("Cancel", role: .cancel) {
                        flow.cancel()
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .buttonStyle(.plain)
                }

                if case .transcribing = flow.phase {
                    Text("Turning voice into text…")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                } else if case .cleaning = flow.phase {
                    Text("Polishing text…")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                }

                if !flow.liveText.isEmpty, !flow.phase.isActive {
                    Text(flow.liveText)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(WatchColors.fg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(WatchColors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if case .copied(let text, _) = flow.phase {
                    HStack(spacing: 8) {
                        Button {
                            Task { await flow.recopy(WatchFlowEntry(id: UUID(), text: text, date: .now)) }
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(WatchColors.accent)
                        .accessibilityLabel("Copy again")

                        Button("Done") {
                            flow.dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(WatchColors.accent)
                        .foregroundStyle(WatchColors.onAccent)
                    }
                } else if case .failed(let message) = flow.phase {
                    Text(message)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button("Try Again") {
                            Task { await flow.start(autoStop: true) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(WatchColors.accent)
                        .foregroundStyle(WatchColors.onAccent)

                        Button("Close") {
                            flow.dismiss()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .background(WatchColors.bg.ignoresSafeArea())
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch flow.phase {
        case .idle:
            WatchStatusPill(title: "Flow", tint: WatchColors.accent)
        case .listening:
            WatchStatusPill(title: "Listening", tint: WatchColors.accent)
        case .transcribing:
            WatchStatusPill(title: "Transcribing…", tint: WatchColors.accent, dot: false, systemImage: "waveform")
        case .cleaning:
            WatchStatusPill(title: "Polishing…", tint: WatchColors.accent, dot: false, systemImage: "sparkles")
        case .copied(_, let immediate):
            WatchStatusPill(
                title: immediate ? "Copied" : (isPhoneReachable ? "Sent to iPhone" : "Queued"),
                tint: WatchColors.success,
                dot: false,
                systemImage: immediate ? "checkmark.circle.fill" : "iphone.and.arrow.forward"
            )
        case .failed:
            WatchStatusPill(title: "Couldn't finish", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
        }
    }

    private var orbMode: WatchAudioOrb.Mode {
        switch flow.phase {
        case .idle: return .idle
        case .listening: return .listening
        case .transcribing, .cleaning: return .working
        case .copied: return .copied
        case .failed: return .failed
        }
    }
}

private struct WatchFlowHistoryView: View {
    @Bindable var flow: WatchFlowController
    @State private var copiedId: UUID?

    var body: some View {
        List {
            ForEach(flow.history) { entry in
                Button {
                    Task {
                        await flow.recopy(entry)
                        copiedId = entry.id
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedId == entry.id { copiedId = nil }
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
                            Image(systemName: copiedId == entry.id ? "checkmark" : "doc.on.doc")
                        }
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(copiedId == entry.id ? WatchColors.success : WatchColors.accent)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("Dictations")
    }
}

// MARK: - Full-Screen Meeting Recorder (+ Always-On Display)

private struct WatchRecordingView: View {
    @Bindable var recorder: WatchMeetingRecorder
    let onOpenMeeting: (String, String) -> Void
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        Group {
            switch recorder.state {
            case .finished(let id, let title):
                finishedCard(meetingId: id, title: title)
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

                // Live transcript lines fetched over HTTPS while recording.
                let recentLines = Array(recorder.liveSegments.suffix(2))
                if !recentLines.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(recentLines) { line in
                            VStack(alignment: .leading, spacing: 1) {
                                if let speaker = line.speakerDisplayName ?? line.speakerLabel, !speaker.isEmpty {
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
                    Text("Starting meeting…")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(WatchColors.muted)
                } else if recorder.state == .stopping {
                    Text("Uploading & summarizing…")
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
            case .uploading:
                WatchStatusPill(title: "Recording", tint: WatchColors.record)
            case .connecting:
                WatchStatusPill(title: "Listening", tint: WatchColors.record)
            case .reconnecting(let held):
                WatchStatusPill(
                    title: held >= 1 ? "Holding \(Int(held))s" : "Reconnecting",
                    tint: WatchColors.warning,
                    dot: false,
                    systemImage: "wifi.exclamationmark"
                )
            case .losingAudio:
                WatchStatusPill(title: "Losing audio", tint: WatchColors.record, dot: false, systemImage: "exclamationmark.triangle.fill")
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
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.bordered)
                .tint(WatchColors.accent)
                .accessibilityLabel(recorder.state == .paused ? "Resume recording" : "Pause recording")

                Button {
                    recorder.stop(save: true)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchColors.record)
                .accessibilityLabel("End and save meeting")
            }
        }
    }

    private func finishedCard(meetingId: String, title: String) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(WatchColors.success)
                Text("Meeting Saved")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                Text("\(title)\nSummary & transcript are on the way.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(WatchColors.muted)
                    .multilineTextAlignment(.center)
                Button("View Meeting") {
                    onOpenMeeting(meetingId, title)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchColors.accent)
                .foregroundStyle(WatchColors.onAccent)

                Button("Done") {
                    recorder.dismissFinished()
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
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

// MARK: - Signed Out & Voice Consent

private struct WatchSignedOutView: View {
    @Bindable var session: WatchSessionManager
    @State private var isChecking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                WatchAudioOrb(mode: .idle, level: 0, size: 52)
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
