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
    @Bindable var obvee: WatchObveeController

    @State private var showVoiceConsent = false
    @State private var pendingConsentAction: ConsentAction?
    @State private var navigationPath = NavigationPath()

    private enum ConsentAction {
        case startFlow
        case startObvee
        case startMeeting(WatchUpcomingEvent?)
    }

    enum Destination: Hashable {
        case meeting(MeetingListItem)
        case meetingById(id: String, title: String)
        case flowHistory
    }

    var body: some View {
        Group {
            if recorder.state.isActive || isFinishedOrFailedRecording {
                WatchRecordingView(
                    recorder: recorder,
                    onOpenMeeting: { id, title in
                        recorder.dismissFinished()
                        navigationPath.append(Destination.meetingById(id: id, title: title))
                    }
                )
            } else if obvee.phase.isPresented {
                WatchObveeView(obvee: obvee)
            } else if flow.phase.isPresented {
                WatchFlowView(flow: flow)
            } else if !session.isSignedIn {
                WatchSignedOutView(session: session)
            } else {
                NavigationStack(path: $navigationPath) {
                    WatchHomeView(
                        session: session,
                        flow: flow,
                        onStartFlow: { startFlow() },
                        onStartObvee: { startObvee() },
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
            obvee.needsVoiceConsent = false
        }) {
            WatchVoiceConsentSheet(
                onAllow: {
                    VoiceConsent.shared.grant()
                    flow.needsVoiceConsent = false
                    recorder.needsVoiceConsent = false
                    obvee.needsVoiceConsent = false
                    showVoiceConsent = false
                    let next = pendingConsentAction
                    pendingConsentAction = nil
                    switch next {
                    case .startFlow:
                        Task { await flow.start(autoStop: true) }
                    case .startObvee:
                        Task { await obvee.startCall() }
                    case .startMeeting(let event):
                        Task { await recorder.start(event: event) }
                    case .none:
                        break
                    }
                },
                onDecline: {
                    flow.needsVoiceConsent = false
                    recorder.needsVoiceConsent = false
                    obvee.needsVoiceConsent = false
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
        .onChange(of: obvee.needsVoiceConsent) { _, needed in
            if needed {
                pendingConsentAction = .startObvee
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

    private func startObvee() {
        if !VoiceConsent.shared.isGranted {
            pendingConsentAction = .startObvee
            showVoiceConsent = true
            return
        }
        Task { await obvee.startCall() }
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
    let onStartObvee: () -> Void
    let onRecordQuick: () -> Void
    let onRecordEvent: (WatchUpcomingEvent) -> Void

    var body: some View {
        List {
            // Primary actions — immediately visible on launch with zero clipping.
            Section {
                Button(action: onStartObvee) {
                    HStack(spacing: 10) {
                        WatchObveeOrb(mode: .listening, level: 0)
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Obvee")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchColors.fg)
                            Text("Talk to your assistant")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(WatchColors.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "phone.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WatchColors.success)
                    }
                    .padding(.vertical, 3)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(WatchColors.surfaceElevated)
                )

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
                Text("Flow, Obvee and meeting recording send your audio to Collabute and its AI transcription providers to create clean text and meeting notes.")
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
