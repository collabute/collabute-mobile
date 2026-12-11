import SwiftUI
import WatchKit

/// An Obvee call, on one screen.
///
/// Hierarchy, top to bottom:
/// 1. Title (system bar): Listening, Thinking, Speaking, Muted.
/// 2. The orb: it moves with your voice while listening, swirls while Obvee
///    works, and pulses while Obvee talks. Tap it to cut Obvee off.
/// 3. One line of text: what Obvee is doing, or what it said.
/// 4. Mute beside End call. A yes/no question swaps them for No / Yes.
struct WatchObveeView: View {
    @Bindable var obvee: WatchObveeController

    var body: some View {
        NavigationStack {
            VStack(spacing: WatchLayout.spaceM) {
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                actions
                    .padding(.bottom, WatchLayout.spaceS)
            }
            .scenePadding(.horizontal)
            .ignoresSafeArea(.container, edges: .bottom)
            .background(WatchColors.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if obvee.awaitingConfirmation, obvee.phase.inCall {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            obvee.endCall()
                        } label: {
                            Image(systemName: "phone.down.fill")
                        }
                        .accessibilityLabel("End call")
                    }
                }
            }
            .animation(.snappy(duration: 0.3), value: obvee.phase)
            .animation(.snappy(duration: 0.3), value: obvee.awaitingConfirmation)
        }
    }

    private var title: String {
        switch obvee.phase {
        case .idle: return "Obvee"
        case .listening: return obvee.isMuted ? "Muted" : "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Obvee"
        case .failed: return "Obvee"
        }
    }

    // MARK: - Stage

    @ViewBuilder
    private var stage: some View {
        if case .failed(let message) = obvee.phase {
            VStack(spacing: WatchLayout.spaceM) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(WatchColors.record)
                Text(message)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(WatchColors.fg)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
            }
        } else {
            VStack(spacing: WatchLayout.spaceM) {
                WatchObveeOrb(mode: orbMode, level: Double(obvee.level))
                    .frame(width: 76, height: 76)
                    .contentShape(Circle())
                    .onTapGesture { obvee.interrupt() }
                    .accessibilityLabel(orbMode == .speaking ? "Stop Obvee" : "Obvee")
                caption
            }
        }
    }

    private var orbMode: WatchObveeOrb.Mode {
        switch obvee.phase {
        case .listening: return obvee.isMuted ? .muted : (obvee.userSpeaking ? .hearing : .listening)
        case .thinking: return .thinking
        case .speaking: return .speaking
        default: return .listening
        }
    }

    private var caption: some View {
        let (text, color) = captionContent
        return Text(text)
            .font(.system(size: 14, design: .rounded))
            .foregroundStyle(color)
            .lineLimit(3)
            .minimumScaleFactor(0.9)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.2), value: text)
    }

    private var captionContent: (String, Color) {
        switch obvee.phase {
        case .thinking:
            return ((obvee.status.map { $0 + "…" }) ?? Self.quote(obvee.heard) ?? "Thinking…", WatchColors.muted)
        case .speaking:
            return (obvee.reply.isEmpty ? "…" : obvee.reply, WatchColors.fg)
        case .listening:
            if obvee.awaitingConfirmation, !obvee.reply.isEmpty { return (obvee.reply, WatchColors.fg) }
            if obvee.isMuted { return ("Obvee can't hear you.", WatchColors.muted) }
            if !obvee.reply.isEmpty { return (obvee.reply, WatchColors.muted) }
            return ("Ask me anything.", WatchColors.muted)
        default:
            return ("", WatchColors.muted)
        }
    }

    private static func quote(_ text: String) -> String? {
        text.isEmpty ? nil : "“\(WatchFlowView.latestWords(of: text, maxCharacters: 60))”"
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        if case .failed = obvee.phase {
            HStack(spacing: WatchLayout.spaceM) {
                WatchCircleButton(systemImage: "xmark", label: "Close") {
                    obvee.dismissFailure()
                }
                WatchPrimaryButton(title: "Try Again", systemImage: nil) {
                    Task { await obvee.startCall() }
                }
            }
        } else if obvee.awaitingConfirmation {
            HStack(spacing: WatchLayout.spaceM) {
                WatchCircleButton(systemImage: "xmark", label: "No") {
                    obvee.answer(false)
                }
                WatchPrimaryButton(title: "Yes", systemImage: "checkmark") {
                    obvee.answer(true)
                }
            }
        } else {
            HStack(spacing: WatchLayout.spaceM) {
                WatchCircleButton(
                    systemImage: obvee.isMuted ? "mic.slash.fill" : "mic.fill",
                    label: obvee.isMuted ? "Unmute" : "Mute"
                ) {
                    obvee.toggleMute()
                }
                WatchPrimaryButton(
                    title: "End",
                    systemImage: "phone.down.fill",
                    tint: WatchColors.record,
                    foreground: .white
                ) {
                    obvee.endCall()
                }
                .accessibilityLabel("End call")
            }
        }
    }
}

/// Obvee's presence on the wrist: a soft, fluid orb.
struct WatchObveeOrb: View {
    enum Mode: Equatable { case listening, hearing, thinking, speaking, muted }

    let mode: Mode
    let level: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || isLuminanceReduced || mode == .muted)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let base = min(size.width, size.height) / 2
                let energy = mode == .hearing || mode == .speaking ? min(1, max(0, level)) : 0
                let breath = 0.5 + 0.5 * sin(t * 1.6)

                // Halo: grows with the voice.
                let haloRadius = base * (0.80 + 0.18 * energy + 0.04 * breath)
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - haloRadius, y: center.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)),
                    with: .radialGradient(
                        Gradient(colors: [tint.opacity(0.35 + 0.25 * energy), tint.opacity(0)]),
                        center: center, startRadius: base * 0.4, endRadius: haloRadius
                    )
                )

                // Body: a blob whose edge ripples.
                let radius = base * (0.56 + 0.10 * energy + 0.02 * breath)
                let ripple = mode == .muted ? 0 : (0.025 + 0.08 * energy + (mode == .thinking ? 0.03 : 0))
                let spin = mode == .thinking ? t * 2.4 : t * 0.7
                var blob = Path()
                let steps = 72
                for i in 0...steps {
                    let a = Double(i) / Double(steps) * 2 * .pi
                    let wobble = sin(a * 3 + spin) * 0.6 + sin(a * 5 - spin * 1.3) * 0.4
                    let r = radius * (1 + ripple * wobble)
                    let p = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
                    if i == 0 { blob.move(to: p) } else { blob.addLine(to: p) }
                }
                blob.closeSubpath()
                let start = CGPoint(x: center.x + cos(spin) * radius, y: center.y + sin(spin) * radius)
                let end = CGPoint(x: center.x - cos(spin) * radius, y: center.y - sin(spin) * radius)
                context.fill(blob, with: .linearGradient(Gradient(colors: [tint, deep]), startPoint: start, endPoint: end))

                // Glint.
                let glint = radius * 0.34
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - radius * 0.42, y: center.y - radius * 0.52, width: glint, height: glint * 0.7)),
                    with: .color(.white.opacity(mode == .muted ? 0.08 : 0.22))
                )
            }
        }
        .accessibilityHidden(true)
    }

    private var tint: Color {
        switch mode {
        case .muted: return Color(white: 0.42)
        case .speaking: return Color(red: 0.80, green: 0.74, blue: 1.0)
        default: return WatchColors.accent
        }
    }

    private var deep: Color {
        mode == .muted ? Color(white: 0.2) : WatchColors.accentDeep
    }
}
