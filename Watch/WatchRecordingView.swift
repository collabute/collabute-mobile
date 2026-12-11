import SwiftUI
import WatchKit

/// Meeting recording on Apple Watch, on one screen, same structure as Flow.
///
/// Hierarchy, top to bottom:
/// 1. Title (system bar, next to the clock): what the recorder is doing.
/// 2. Stage: running time, the live waveform, and the newest transcript line
///    (or the one thing that needs attention, such as a dropped connection).
/// 3. Actions at the bottom: pause/resume beside one primary End button that
///    answers Double Tap. Discard sits in the corner for the first seconds.
struct WatchRecordingView: View {
    @Bindable var recorder: WatchMeetingRecorder
    let onOpenMeeting: (String, String) -> Void
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        NavigationStack {
            VStack(spacing: WatchLayout.spaceM) {
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !isLuminanceReduced {
                    actions
                        .padding(.bottom, WatchLayout.spaceS)
                }
            }
            .scenePadding(.horizontal)
            .ignoresSafeArea(.container, edges: .bottom)
            .background(WatchColors.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if canDiscard, !isLuminanceReduced {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            WKInterfaceDevice.current().play(.click)
                            recorder.stop(save: false)
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(recorder.state == .preparing ? "Cancel" : "Discard recording")
                    }
                }
            }
            .animation(.snappy(duration: 0.28), value: stageKey)
        }
    }

    // MARK: - Title

    private var title: String {
        switch recorder.state {
        case .idle, .preparing: return "Starting"
        case .recording: return "Recording"
        case .paused: return "Paused"
        case .stopping: return "Saving"
        case .finished: return "Saved"
        case .failed: return "Meeting"
        }
    }

    /// Cancel while starting; discard only in the first seconds so a long
    /// meeting can't be thrown away by a stray tap.
    private var canDiscard: Bool {
        switch recorder.state {
        case .preparing: return true
        case .recording, .paused: return recorder.elapsed < 10
        default: return false
        }
    }

    // MARK: - Stage

    private enum StageKey: Hashable { case live, finished, failed }

    private var stageKey: StageKey {
        switch recorder.state {
        case .finished: return .finished
        case .failed: return .failed
        default: return .live
        }
    }

    @ViewBuilder
    private var stage: some View {
        switch recorder.state {
        case .finished(_, let meetingTitle):
            finishedStage(meetingTitle)
        case .failed(let message):
            failedStage(message)
        default:
            liveStage
        }
    }

    private var liveStage: some View {
        VStack(spacing: WatchLayout.spaceM) {
            HStack(spacing: WatchLayout.spaceS + 2) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                    .opacity(recorder.state == .recording ? 1 : 0.6)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Self.formatElapsed(Int(recorder.elapsed)))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WatchColors.fg.opacity(isLuminanceReduced ? 0.7 : 1))
                        .contentTransition(.numericText())
                }
            }

            if !isLuminanceReduced {
                WatchLiveWaveform(levels: recorder.levels, mode: waveformMode, tint: waveformTint)
                    .frame(height: 32)
            }

            liveLine
        }
    }

    private var waveformMode: WatchLiveWaveform.Mode {
        recorder.state == .recording ? .live : .working
    }

    private var waveformTint: Color {
        switch recorder.state {
        case .recording: return WatchColors.record
        case .paused: return WatchColors.warning
        default: return WatchColors.accent
        }
    }

    private var dotColor: Color {
        switch recorder.state {
        case .recording: return recorder.delivery.needsAttention ? WatchColors.warning : WatchColors.record
        case .paused: return WatchColors.warning
        default: return WatchColors.accent
        }
    }

    /// One line: what needs attention if anything does, else the newest words.
    private var liveLine: some View {
        let (text, color) = liveLineContent
        return Text(text)
            .font(.system(size: 13, design: .rounded))
            .foregroundStyle(color)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.2), value: text)
    }

    private var liveLineContent: (String, Color) {
        switch recorder.state {
        case .preparing:
            return ("Starting your meeting…", WatchColors.muted)
        case .stopping:
            return ("Saving the last audio…", WatchColors.muted)
        case .paused:
            return ("Paused. Nothing is recorded.", WatchColors.muted)
        default:
            break
        }
        switch recorder.delivery {
        case .transcriptionOff:
            return ("Recording. Transcription is off.", WatchColors.muted)
        case .losingAudio:
            return ("Connection too slow. Some audio was lost.", WatchColors.record)
        case .reconnecting(let held):
            return (held >= 1 ? "Reconnecting. Holding \(Int(held))s of audio." : "Reconnecting…", WatchColors.warning)
        case .connecting, .uploading, .live:
            let text = recorder.liveText
            if text.isEmpty {
                return (recorder.uploadedSeconds > 0 ? "Listening…" : "Connecting…", WatchColors.muted)
            }
            return (WatchFlowView.latestWords(of: text, maxCharacters: 44), WatchColors.fg)
        }
    }

    private func finishedStage(_ meetingTitle: String) -> some View {
        VStack(spacing: WatchLayout.spaceM) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(WatchColors.success)
                .symbolEffect(.bounce, value: stageKey)
            Text(meetingTitle)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchColors.fg)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text("Notes and transcript are on the way.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchColors.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func failedStage(_ message: String) -> some View {
        VStack(spacing: WatchLayout.spaceM) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 24))
                .foregroundStyle(WatchColors.record)
            Text(message)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(WatchColors.fg)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.85)
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        switch recorder.state {
        case .idle, .preparing, .stopping:
            ProgressView()
                .tint(WatchColors.accent)
                .frame(height: WatchLayout.buttonHeight)
        case .recording, .paused:
            HStack(spacing: WatchLayout.spaceM) {
                WatchCircleButton(
                    systemImage: recorder.state == .paused ? "play.fill" : "pause.fill",
                    label: recorder.state == .paused ? "Resume recording" : "Pause recording"
                ) {
                    if recorder.state == .paused { recorder.resume() } else { recorder.pause() }
                }
                WatchPrimaryButton(
                    title: "End",
                    systemImage: "stop.fill",
                    tint: WatchColors.record,
                    foreground: .white
                ) {
                    recorder.stop(save: true)
                }
                .accessibilityLabel("End and save meeting")
            }
        case .finished(let id, let meetingTitle):
            HStack(spacing: WatchLayout.spaceM) {
                WatchCircleButton(systemImage: "xmark", label: "Close") {
                    recorder.dismissFinished()
                }
                WatchPrimaryButton(title: "Open", systemImage: nil) {
                    onOpenMeeting(id, meetingTitle)
                }
            }
        case .failed:
            WatchPrimaryButton(title: "OK", systemImage: nil) {
                recorder.dismissFinished()
            }
        }
    }

    static func formatElapsed(_ total: Int) -> String {
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension WatchMeetingRecorder.Delivery {
    var needsAttention: Bool {
        switch self {
        case .reconnecting, .losingAudio: return true
        default: return false
        }
    }
}
