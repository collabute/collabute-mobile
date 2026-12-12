import SwiftUI
import DesignSystem
import Audio

public struct RecordingScreen: View {
    @State private var session: RecordingSession
    @Environment(\.dismiss) private var dismiss
    @State private var showingDiscardConfirm = false
    @State private var showOptions = false

    public init(session: RecordingSession) {
        _session = State(initialValue: session)
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            backgroundGradient
            content
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task { if session.state == .idle { await session.start() } }
        .onDisappear { session.screenDismissed() }
        .sensoryFeedback(trigger: session.state) { old, new in Self.feedback(from: old, to: new) }
        .onChange(of: session.state) { _, newValue in
            if case .finished = newValue { dismiss() }
            if let announcement = Self.announcement(for: newValue) {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .confirmationDialog(
            "Discard this recording?",
            isPresented: $showingDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                session.cancelAndDiscard(); dismiss()
            }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text("Audio captured so far will be lost.")
        }
    }

    private var backgroundGradient: some View {
        RadialGradient(
            colors: [CBColors.cardElev, CBColors.bg],
            center: .center, startRadius: 10, endRadius: 520
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .idle, .preparing:
            preparingView
        case .stopping:
            stoppingView
        case .failed(let message):
            failureView(message)
        default:
            recordingView
        }
    }

    /// Discard needs a confirmation whenever audio has been captured,
    /// paused or not.
    private func requestDiscard() {
        if session.state.isCapturing {
            showingDiscardConfirm = true
        } else {
            session.cancelAndDiscard(); dismiss()
        }
    }

    // MARK: - States

    private var preparingView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(.white)
            Text("Getting ready…")
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.muted)
            // Stop isn't offered until the recording has started; this
            // cancels without creating anything.
            Button("Cancel") {
                session.cancelAndDiscard(); dismiss()
            }
            .font(.cb(size: 14, weight: .semibold))
            .foregroundStyle(CBColors.muted)
            .frame(minWidth: 88, minHeight: 44)
            .padding(.top, 8)
        }
        .accessibilityElement(children: .contain)
    }

    private var stoppingView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(.white)
            Text("Finishing up…")
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.muted)
            Text("Saving meeting and transcript")
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.mutedStrong)
        }
        .accessibilityElement(children: .combine)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 16) {
            if session.permissionDenied {
                Image(systemName: "mic.slash")
                    .font(.cb(size: 36))
                    .foregroundStyle(CBColors.warning)
                    .accessibilityHidden(true)
                Text("Microphone access required")
                    .font(.cb(size: 17, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                Text("Turn on microphone access for Collabute in Settings to record meetings.")
                    .font(.cb(size: 13))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                primaryButton("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.cb(size: 32))
                    .foregroundStyle(CBColors.warning)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.cb(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                if session.meetingId != nil {
                    primaryButton("Try Again") {
                        Task { await session.retryFinalize() }
                    }
                }
            }
            Button("Close") { dismiss() }
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.muted)
                .frame(minWidth: 88, minHeight: 44)
                .padding(.top, 8)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.s))
        }
    }

    /// Portrait stacks everything; a wide screen puts the transcript beside the
    /// clock and controls; partly folded, the transcript takes one side of the
    /// fold and the controls the other (the lower half on a table).
    private var recordingView: some View {
        CBFoldAware {
            GeometryReader { geo in
                Group {
                    if geo.size.width > geo.size.height {
                        VStack(spacing: 0) {
                            topBar
                            HStack(spacing: 0) {
                                captureColumn(levelHeight: min(120, max(48, geo.size.height * 0.16)))
                                    .frame(width: min(420, geo.size.width * 0.42))
                                LiveTranscriptView(session: session)
                                    .cbReadableWidth()
                                    .padding(.vertical, 12)
                            }
                        }
                    } else {
                        VStack(spacing: 0) {
                            topBar
                            RecordingClock(session: session)
                                .padding(.top, 20)
                            notice
                            LiveLevel(session: session)
                                .frame(height: 120)
                                .padding(.horizontal, 24)
                            LiveTranscriptView(session: session)
                                .cbReadableWidth()
                                .padding(.bottom, 12)
                            controls
                                .padding(.bottom, 14)
                            consentLine
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        } primary: {
            VStack(spacing: 0) {
                topBar
                LiveTranscriptView(session: session)
                    .cbReadableWidth()
                    .padding(.vertical, 12)
            }
        } secondary: {
            captureColumn(levelHeight: 72)
        }
    }

    private func captureColumn(levelHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            RecordingClock(session: session)
            notice
            LiveLevel(session: session)
                .frame(height: levelHeight)
                .padding(.horizontal, 24)
            controls
                .padding(.bottom, 14)
            consentLine
            Spacer(minLength: 0)
        }
    }

    private var notice: some View {
        RecordingNotice(session: session)
            .padding(.horizontal, 24)
            .padding(.top, 12)
    }

    private var consentLine: some View {
        Text("Let everyone know they're being recorded.")
            .font(.cb(size: 12))
            .foregroundStyle(CBColors.muted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
    }

    // MARK: - UI parts

    private var topBar: some View {
        HStack {
            glassIconButton("chevron.down", label: "Discard recording", action: requestDiscard)
            Spacer()
            RecordingStatusChip(session: session)
            Spacer()
            glassIconButton("ellipsis", label: "Recording options") { showOptions = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .confirmationDialog("Recording options", isPresented: $showOptions, titleVisibility: .visible) {
            if session.state == .paused {
                Button("Resume") { Task { await session.togglePause() } }
            } else if session.state == .recording {
                Button("Pause") { Task { await session.togglePause() } }
            }
            Button("Stop & save") { session.stop(save: true) }
            Button("Discard", role: .destructive, action: requestDiscard)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func glassIconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.cb(size: 17, weight: .medium))
                .foregroundStyle(CBColors.fg.opacity(0.85))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    private var controls: some View {
        HStack(spacing: 24) {
            glassCircleButton(icon: "xmark", label: "Discard recording", action: requestDiscard)

            Button {
                // Switches to .stopping at once so the finishing view shows
                // on the next frame; the screen closes once .finished lands.
                session.stop(save: true)
            } label: {
                ZStack {
                    Circle()
                        .fill(CBColors.record)
                        .frame(width: 82, height: 82)
                        .shadow(color: CBColors.record.opacity(0.5), radius: 18, y: 8)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.white)
                        .frame(width: 26, height: 26)
                }
            }
            .buttonStyle(.cbPress(scale: 0.94, pressedOpacity: 0.86))
            .disabled(!session.state.isCapturing)
            .accessibilityLabel("Stop and save")

            glassCircleButton(
                icon: session.state == .paused ? "play.fill" : "pause.fill",
                label: session.state == .paused ? "Resume recording" : "Pause recording"
            ) {
                Task { await session.togglePause() }
            }
            .disabled(!session.state.isCapturing)
        }
    }

    private func glassCircleButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.cb(size: 22, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .frame(width: 56, height: 56)
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    /// Felt when recording starts or resumes, pauses, stops or fails.
    nonisolated static func feedback(from old: RecordingSession.State, to new: RecordingSession.State) -> SensoryFeedback? {
        switch new {
        case .recording: return .start
        case .paused: return old == .recording ? .impact(weight: .medium) : nil
        case .stopping: return (old == .recording || old == .paused) ? .stop : nil
        case .failed: return .error
        default: return nil
        }
    }

    private static func announcement(for state: RecordingSession.State) -> String? {
        switch state {
        case .recording: return "Recording"
        case .paused: return "Recording paused"
        case .stopping: return "Saving recording"
        case .failed(let message): return message
        default: return nil
        }
    }
}

// MARK: - Live pieces
//
// Each reads only the session properties it shows, so a level, interim line
// or connection change re-renders that piece and not the whole screen.

private struct RecordingClock: View {
    let session: RecordingSession
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 52

    var body: some View {
        VStack(spacing: 4) {
            Text(session.calendarEvent?.title.uppercased() ?? "NEW MEETING")
                .font(.cb(size: 14, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(CBColors.mutedStrong)
                .lineLimit(1)
                .padding(.horizontal, 24)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let total = Int(session.elapsed)
                Text(Self.format(total))
                    .font(.cbMono(size: min(timerSize, 72)))
                    .tracking(-1.5)
                    .foregroundStyle(CBColors.fg)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .accessibilityLabel("Recording time")
                    .accessibilityValue(Duration.seconds(total).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
            }
        }
    }

    static func format(_ total: Int) -> String {
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

private struct RecordingStatusChip: View {
    let session: RecordingSession

    var body: some View {
        Group {
            if session.state == .paused {
                Chip("Paused", tint: .warning, systemImage: "pause.fill")
            } else {
                switch session.delivery {
                case .reconnecting:
                    Chip("Reconnecting", tint: .warning, systemImage: "wifi.exclamationmark")
                case .notSaving:
                    Chip("Not saving", tint: .record, systemImage: "exclamationmark.triangle.fill")
                case .losingAudio:
                    Chip("Losing audio", tint: .record, systemImage: "exclamationmark.triangle.fill")
                case .connecting:
                    Chip("Connecting", tint: .muted, systemImage: "circle.dotted")
                case .live, .transcriptionOff:
                    Chip("Recording", tint: .record, systemImage: "circle.fill")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Why the recording isn't plainly running: paused by a call, the mic
/// stopped, the link is down, or nothing is being sent.
private struct RecordingNotice: View {
    let session: RecordingSession

    var body: some View {
        if let text {
            Text(text)
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.fgSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var text: String? {
        if session.state == .paused {
            switch session.pauseReason {
            case .interruption: return "Paused by a call or another app. Tap resume to keep recording."
            case .microphoneLost(let message): return message
            case .user, .none: return nil
            }
        }
        switch session.delivery {
        case .reconnecting:
            let held = Int(session.heldSeconds)
            return held > 0
                ? "No connection. Holding \(held)s of audio to send when it's back."
                : "No connection. Audio is held and sent when it's back."
        case .losingAudio(let lost):
            let held = Int(session.heldSeconds)
            return held >= 1
                ? "No connection for too long. Only the last \(held)s of audio can be held, so \(Self.duration(lost)) has been lost so far."
                : "No connection. About \(Self.duration(lost)) of audio has been lost so far."
        case .notSaving:
            return "Collabute can't reach the server, so this audio isn't being saved. Stop to keep what was saved."
        case .transcriptionOff:
            return "Live transcription is off in Settings, so this recording won't get a transcript."
        case .live:
            let lost = session.lostSeconds
            return lost > 0 ? "About \(Self.duration(lost)) of this recording couldn't be saved." : nil
        case .connecting:
            return nil
        }
    }

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(Int(seconds.rounded())).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
    }
}

private struct LiveLevel: View {
    let session: RecordingSession

    var body: some View {
        WaveformVisualizer(isActive: session.state == .recording, level: session.audioLevel)
            .frame(maxHeight: .infinity)
    }
}

/// The live transcript: follows new lines until the user scrolls up (48 pt
/// from the bottom, decided while they scroll), jumps instantly, and offers
/// "Jump to latest" while scrolled up. Interim words are faded.
private struct LiveTranscriptView: View {
    let session: RecordingSession
    @State private var following = true
    @State private var userScrolling = false
    @State private var position = ScrollPosition(edge: .bottom)
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 11

    private static let followSlack: CGFloat = 48

    var body: some View {
        let lines = session.transcript.lines
        ZStack(alignment: .bottom) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(lines) { line in
                        row(line)
                    }
                    if lines.isEmpty {
                        Text(session.delivery == .transcriptionOff ? "Transcription is off" : "Listening for speech…")
                            .font(.cb(size: min(textSize, 22) - 2))
                            .foregroundStyle(CBColors.muted)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .scrollTargetLayout()
            }
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY <= Self.followSlack
            } action: { _, nearBottom in
                if userScrolling { following = nearBottom }
            }
            .onChange(of: lines.last) { _, _ in
                if following { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: lines.count) { _, _ in
                if following { position.scrollTo(edge: .bottom) }
            }

            if !following {
                Button {
                    following = true
                    position.scrollTo(edge: .bottom)
                } label: {
                    Label("Jump to latest", systemImage: "arrow.down")
                        .font(.cb(size: 13, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
    }

    private func row(_ line: LiveTranscriptSegment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Self.speakerLabel(line).uppercased())
                .font(.cb(size: min(labelSize, 18), weight: .bold))
                .tracking(0.4)
                .foregroundStyle(CBColors.muted)
                .frame(minWidth: 60, alignment: .leading)
            Text(line.text)
                .font(.cb(size: min(textSize, 28)))
                .foregroundStyle(CBColors.fg.opacity(line.isFinal ? 1 : 0.55))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .id(line.id)
    }

    static func speakerLabel(_ line: LiveTranscriptSegment) -> String {
        if let name = line.speakerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        switch line.speaker {
        case "me": return "You"
        case "room": return "Room"
        case "unknown": return "Speaker"
        default:
            if line.speaker.hasPrefix("them-"), let n = Int(line.speaker.dropFirst(5)) { return "Speaker \(n)" }
            return line.speaker
        }
    }
}
