import SwiftUI
import WatchKit

/// Flow on Apple Watch, on one screen with no scrolling while you talk.
///
/// Hierarchy, top to bottom:
/// 1. Title (system bar, next to the clock): what Flow is doing.
/// 2. Stage: the live waveform and the words as they're understood, or the
///    finished text.
/// 3. One primary action at the bottom (Done / Try Again), reachable with
///    Double Tap; Cancel sits in the corner.
struct WatchFlowView: View {
    @Bindable var flow: WatchFlowController

    /// One spacing scale for the whole screen.
    private enum Spacing {
        static let s: CGFloat = 4
        static let m: CGFloat = 8
    }
    private let buttonHeight: CGFloat = 36

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.m) {
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                actions
                    .padding(.bottom, Spacing.s)
            }
            .scenePadding(.horizontal)
            // Sit the action on the bottom edge like system apps do; the
            // capsule's round ends follow the display's corners.
            .ignoresSafeArea(.container, edges: .bottom)
            .background(WatchColors.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if flow.phase.isActive {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            WKInterfaceDevice.current().play(.click)
                            flow.cancel()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Cancel dictation")
                    }
                }
            }
            .animation(.snappy(duration: 0.28), value: stageKey)
        }
    }

    // MARK: - Title

    private var title: String {
        switch flow.phase {
        case .idle, .listening: return "Listening"
        case .finishing: return "Writing"
        case .done:
            switch flow.delivery {
            case .copied: return "Copied"
            default: return "Done"
            }
        case .failed: return "Flow"
        }
    }

    // MARK: - Stage

    private enum StageKey: Hashable { case listening, finishing, done, failed }

    private var stageKey: StageKey {
        switch flow.phase {
        case .idle, .listening: return .listening
        case .finishing: return .finishing
        case .done: return .done
        case .failed: return .failed
        }
    }

    @ViewBuilder
    private var stage: some View {
        switch flow.phase {
        case .idle, .listening:
            listeningStage
        case .finishing:
            finishingStage
        case .done(let text):
            doneStage(text)
        case .failed(let message):
            failedStage(message)
        }
    }

    private var listeningStage: some View {
        VStack(spacing: Spacing.m) {
            WatchLiveWaveform(levels: flow.levels, mode: .live)
                .frame(height: 44)

            liveWords(placeholder: "Start speaking")
        }
    }

    private var finishingStage: some View {
        VStack(spacing: Spacing.m) {
            WatchLiveWaveform(levels: flow.levels, mode: .working)
                .frame(height: 44)
            liveWords(placeholder: "Turning your voice into text…")
        }
    }

    /// The last couple of lines of what's been understood so far.
    private func liveWords(placeholder: String) -> some View {
        Group {
            if flow.liveText.isEmpty {
                Text(placeholder)
                    .foregroundStyle(WatchColors.muted)
            } else {
                Text(Self.latestWords(of: flow.liveText))
                    .foregroundStyle(WatchColors.fg)
            }
        }
        .font(.system(size: 14, design: .rounded))
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .contentTransition(.opacity)
    }

    /// The newest words that fit in two lines, cut at a word boundary.
    static func latestWords(of text: String, maxCharacters: Int = 40) -> String {
        guard text.count > maxCharacters else { return text }
        var words: [Substring] = []
        var length = 0
        for word in text.split(separator: " ").reversed() {
            if length + word.count + 1 > maxCharacters, !words.isEmpty { break }
            words.insert(word, at: 0)
            length += word.count + 1
        }
        return "…" + words.joined(separator: " ")
    }

    private func doneStage(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ScrollView {
                Text(text)
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            deliveryLine
        }
    }

    @ViewBuilder
    private var deliveryLine: some View {
        let (icon, label, tint): (String, String, Color) = switch flow.delivery {
        case .none, .sending: ("iphone", "Sending to iPhone…", WatchColors.muted)
        case .copied: ("checkmark.circle.fill", "On iPhone clipboard", WatchColors.success)
        case .tapOnPhone(alert: true): ("hand.tap.fill", "Tap alert on iPhone", WatchColors.warning)
        case .tapOnPhone(alert: false): ("iphone", "Open iPhone app to copy", WatchColors.warning)
        case .queued: ("clock", "Sends when iPhone connects", WatchColors.muted)
        }
        Label {
            Text(label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } icon: {
            Image(systemName: icon)
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentTransition(.opacity)
        .animation(.easeOut(duration: 0.2), value: flow.delivery)
    }

    private func failedStage(_ message: String) -> some View {
        VStack(spacing: Spacing.m) {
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
        switch flow.phase {
        case .idle, .listening:
            primaryButton("Done", systemImage: "checkmark") {
                Task { await flow.stop() }
            }
            .accessibilityLabel("Stop and copy")
        case .finishing:
            // Same height as the button it replaces, so nothing jumps.
            ProgressView()
                .tint(WatchColors.accent)
                .frame(height: buttonHeight)
        case .done:
            HStack(spacing: Spacing.m) {
                secondaryButton(systemImage: "mic.fill", label: "Dictate again") {
                    Task { await flow.start(autoStop: true) }
                }
                primaryButton("Done", systemImage: nil) {
                    flow.dismiss()
                }
            }
        case .failed:
            HStack(spacing: Spacing.m) {
                secondaryButton(systemImage: "xmark", label: "Close") {
                    flow.dismiss()
                }
                primaryButton("Try Again", systemImage: nil) {
                    Task { await flow.start(autoStop: true) }
                }
            }
        }
    }

    private func primaryButton(_ title: String, systemImage: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.s) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .frame(maxWidth: .infinity, minHeight: buttonHeight)
            .foregroundStyle(WatchColors.onAccent)
            .background(WatchColors.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .handGestureShortcut(.primaryAction)
    }

    private func secondaryButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(WatchColors.fg)
                .frame(width: buttonHeight, height: buttonHeight)
                .background(WatchColors.surfaceElevated, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Voice-memo style waveform: one bar per audio slice, newest on the right,
/// scrolling left as you talk. While Flow is working it settles into a slow
/// travelling wave.
struct WatchLiveWaveform: View {
    enum Mode { case live, working }

    let levels: [Float]
    let mode: Mode
    var tint: Color = WatchColors.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let barCount = 26

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: mode == .live || reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let gap: CGFloat = 3
                let barWidth = max(2, (size.width - gap * CGFloat(barCount - 1)) / CGFloat(barCount))
                for i in 0..<barCount {
                    let value: CGFloat
                    let opacity: Double
                    switch mode {
                    case .live:
                        let index = levels.count - barCount + i
                        value = index >= 0 ? CGFloat(levels[index]) : 0
                        // Older bars fade a little so the newest reads as "now".
                        opacity = 0.45 + 0.55 * Double(i) / Double(barCount - 1)
                    case .working:
                        let wave = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(t * 4.2 - Double(i) * 0.42)
                        value = 0.10 + 0.22 * CGFloat(wave)
                        opacity = 0.35 + 0.4 * wave
                    }
                    let height = max(barWidth, value * size.height)
                    let rect = CGRect(
                        x: CGFloat(i) * (barWidth + gap),
                        y: (size.height - height) / 2,
                        width: barWidth,
                        height: height
                    )
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .color(tint.opacity(opacity))
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}
