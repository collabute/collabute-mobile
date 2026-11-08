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
        .task { if session.state == .idle { await session.start() } }
        .onChange(of: session.state) { _, newValue in
            if case .finished = newValue { dismiss() }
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
            colors: [Color(white: 0.15), .black],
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

    private var stoppingView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(.white)
            Text("Finishing up…")
                .font(.system(size: 14))
                .foregroundStyle(CBColors.muted)
            Text("Saving meeting and transcript")
                .font(.system(size: 12))
                .foregroundStyle(CBColors.mutedStrong)
        }
    }

    // MARK: - States

    private var preparingView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(.white)
            Text("Getting ready…")
                .font(.system(size: 14))
                .foregroundStyle(CBColors.muted)
        }
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 14) {
            if session.permissionDenied {
                Image(systemName: "mic.slash")
                    .font(.system(size: 36))
                    .foregroundStyle(CBColors.warning)
                Text("Microphone access required")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Enable microphone access in Settings to capture meetings.")
                    .font(.system(size: 13))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Open Settings")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(CBColors.accent, in: RoundedRectangle(cornerRadius: 14))
                }
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(CBColors.warning)
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                if session.meetingId != nil {
                    Button {
                        Task { await session.retryFinalize() }
                    } label: {
                        Text("Try Again")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(CBColors.accent, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            Button("Close") { dismiss() }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.muted)
                .padding(.top, 8)
        }
    }

    private var recordingView: some View {
        VStack(spacing: 0) {
            topBar
            titleSection
            Spacer(minLength: 0)
            visualization
            Spacer(minLength: 0)
            liveTranscriptStrip
                .padding(.bottom, 10)
            controls
                .padding(.bottom, 40)
        }
    }

    // MARK: - UI parts

    private var topBar: some View {
        HStack {
            GlassPillButton(systemImage: "chevron.down") {
                if case .recording = session.state { showingDiscardConfirm = true }
                else { session.cancelAndDiscard(); dismiss() }
            }
            Spacer()
            recordingChip
            Spacer()
            GlassPillButton(systemImage: "ellipsis") { showOptions = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .confirmationDialog("Recording options", isPresented: $showOptions, titleVisibility: .visible) {
            if case .paused = session.state {
                Button("Resume") { Task { await session.togglePause() } }
            } else if case .recording = session.state {
                Button("Pause") { Task { await session.togglePause() } }
            }
            Button("Stop & save") { session.stop(save: true) }
            Button("Discard", role: .destructive) {
                if case .recording = session.state { showingDiscardConfirm = true }
                else { session.cancelAndDiscard(); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var recordingChip: some View {
        if case .paused = session.state {
            Chip("Paused", tint: .warning, systemImage: "pause.fill")
        } else {
            Chip("Recording", tint: .record, systemImage: "circle.fill")
        }
    }

    private var titleSection: some View {
        VStack(spacing: 4) {
            Text("NEW MEETING")
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(CBColors.mutedStrong)
            Text(timerText)
                .font(.system(size: 56, weight: .light))
                .tracking(-1.5)
                .foregroundStyle(.white)
                .monospacedDigit()
        }
        .padding(.top, 18)
    }

    private var timerText: String {
        let total = Int(session.elapsed)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }

    private var visualization: some View {
        WaveformVisualizer(
            isActive: session.state == .recording,
            level: session.audioLevel
        )
        .padding(.horizontal, 24)
    }

    private var liveTranscriptStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(session.latestTranscripts.enumerated()), id: \.element.id) { idx, line in
                let isLast = idx == session.latestTranscripts.count - 1
                HStack(alignment: .top, spacing: 10) {
                    Text(line.speaker.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(CBColors.muted)
                        .frame(minWidth: 60, alignment: .leading)
                    Text(line.text)
                        .font(.system(size: 14))
                        .foregroundStyle(CBColors.fg)
                        .lineSpacing(3)
                }
                .opacity(isLast ? 1 : 0.5)
            }
            if session.latestTranscripts.isEmpty {
                Text("Listening for speech…")
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: 22) {
            glassCircleButton(icon: "xmark", size: 56) {
                if case .recording = session.state {
                    showingDiscardConfirm = true
                } else {
                    session.cancelAndDiscard(); dismiss()
                }
            }

            Button {
                // Fire-and-forget: switches the session into .stopping
                // immediately so the UI swaps to the stoppingView on the next
                // frame, rather than waiting for the endMeeting API call to
                // return before anything visual changes. The onChange below
                // pops the screen once .finished lands.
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
                .opacity(session.state == .stopping ? 0.5 : 1.0)
            }
            .buttonStyle(.cbPress(scale: 0.94, pressedOpacity: 0.86))
            .disabled(session.state == .stopping)

            glassCircleButton(
                icon: session.state == .paused ? "play.fill" : "pause.fill",
                size: 56
            ) {
                Task { await session.togglePause() }
            }
            .disabled(session.state == .stopping)
        }
    }

    private func glassCircleButton(icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .glassEffect(.regular.interactive(), in: .circle)
    }
}
