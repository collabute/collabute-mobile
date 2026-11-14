import DesignSystem
import SwiftUI

/// Talking to Obvee: a full-screen conversation on the night field. An orb
/// that breathes with the voice, what you said, what Obvee is saying, End.
public struct ObveeView: View {
    @Bindable var session: ObveeSession
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var heardSize: CGFloat = 15
    @ScaledMetric(relativeTo: .title3) private var saidSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var statusSize: CGFloat = 14

    public init(session: ObveeSession) {
        self.session = session
    }

    public var body: some View {
        ZStack {
            CBColors.bg.ignoresSafeArea()
            CBLandscape(phase: .night)
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(0.55)
                .ignoresSafeArea()

            VStack(spacing: CBSpacing.xl) {
                HStack {
                    Text("Obvee")
                        .font(.cbDisplay(size: 24, weight: .medium))
                        .foregroundStyle(CBColors.fg)
                    Spacer()
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.top, CBSpacing.l)

                Spacer()
                ObveeOrb(session: session)
                Text(statusLine)
                    .font(.cb(size: statusSize, weight: .medium))
                    .foregroundStyle(CBColors.mutedStrong)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)

                VStack(spacing: CBSpacing.m) {
                    if !session.heard.isEmpty {
                        Text(session.heard)
                            .font(.cb(size: heardSize))
                            .foregroundStyle(CBColors.muted)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }
                    if !session.said.isEmpty {
                        Text(session.said)
                            .font(.cbDisplay(size: saidSize, weight: .regular))
                            .foregroundStyle(CBColors.fg)
                            .multilineTextAlignment(.center)
                            .lineLimit(6)
                    }
                }
                .padding(.horizontal, CBSpacing.xl)
                .frame(minHeight: 120, alignment: .top)
                .animation(CBMotion.fast, value: session.said)

                Spacer()

                Button {
                    if session.phase.isLive {
                        session.stop(reason: nil)
                    }
                    dismiss()
                } label: {
                    Label(session.phase.isLive ? "End" : "Close", systemImage: "xmark")
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .padding(.horizontal, CBSpacing.xl)
                        .frame(minHeight: 44)
                        .background(CBColors.fg, in: Capsule())
                }
                .accessibilityLabel(session.phase.isLive ? "End conversation" : "Close")
                .padding(.bottom, CBSpacing.xxl)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if !session.phase.isLive { await session.start() }
        }
        .onChange(of: session.phase) { _, phase in
            if case .ended(nil) = phase { dismiss() }
        }
    }

    private var statusLine: String {
        switch session.phase {
        case .idle, .connecting: return "Connecting…"
        case .listening: return "Listening"
        case .working: return "On it…"
        case .speaking: return "Obvee"
        case .ended(let reason): return reason ?? "Conversation ended"
        }
    }
}

/// The orb that breathes with the voice. Only this view redraws with the
/// level, at most 30 times a second while live; with Reduce Motion it stays
/// still.
private struct ObveeOrb: View {
    let session: ObveeSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothed = Smoothed()

    private final class Smoothed {
        var value: CGFloat = 0
    }

    var body: some View {
        let animate = session.phase.isLive && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animate)) { context in
            let pulse = 1 + currentLevel(animate) * 0.35
            let speakingSwell = animate && session.phase == .speaking
                ? 1.04 + 0.04 * sin(context.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.2)
                : pulse
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [CBColors.accent.opacity(0.55), CBColors.accent.opacity(0)], center: .center, startRadius: 10, endRadius: 140))
                    .frame(width: 280, height: 280)
                    .scaleEffect(speakingSwell)
                Circle()
                    .fill(LinearGradient(colors: [CBColors.pearl, CBColors.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 120, height: 120)
                    .scaleEffect(pulse)
                    .shadow(color: CBColors.accent.opacity(0.5), radius: 30)
                if session.phase == .working || session.phase == .connecting {
                    ProgressView().controlSize(.large).tint(CBColors.bg)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func currentLevel(_ animate: Bool) -> CGFloat {
        guard animate else {
            smoothed.value = 0
            return 0
        }
        let target = CGFloat(min(session.level, 1))
        smoothed.value += (target - smoothed.value) * 0.35
        return smoothed.value
    }
}
