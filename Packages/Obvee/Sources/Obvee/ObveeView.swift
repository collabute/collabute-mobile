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

            CBFoldAware {
                GeometryReader { geo in
                    Group {
                        if geo.size.width > geo.size.height {
                            VStack(spacing: 0) {
                                title
                                HStack(spacing: 0) {
                                    presence
                                    conversation
                                }
                            }
                        } else {
                            VStack(spacing: CBSpacing.xl) {
                                title
                                Spacer()
                                ObveeOrb(session: session, diameter: Self.stackedOrbDiameter(in: geo.size))
                                status
                                captions
                                Spacer()
                                endButton
                                    .padding(.bottom, CBSpacing.xxl)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            } primary: {
                VStack(spacing: 0) {
                    title
                    presence
                }
            } secondary: {
                conversation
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

    /// 280 points on an iPhone in portrait; larger on a wide display, and
    /// smaller where the height is short (iPhone Duo closed), leaving about
    /// 420 points for the title, captions and End.
    private static func stackedOrbDiameter(in size: CGSize) -> CGFloat {
        min(max(280, min(360, size.width * 0.42)), max(160, size.height - 420))
    }

    private var title: some View {
        HStack {
            Text("Obvee")
                .font(.cbDisplay(size: 24, weight: .medium))
                .foregroundStyle(CBColors.fg)
            Spacer()
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.top, CBSpacing.l)
    }

    private var status: some View {
        Text(statusLine)
            .font(.cb(size: statusSize, weight: .medium))
            .foregroundStyle(CBColors.mutedStrong)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.updatesFrequently)
    }

    /// The orb and the status line, filling one side of a wide or folded layout.
    private var presence: some View {
        GeometryReader { geo in
            VStack(spacing: CBSpacing.xl) {
                ObveeOrb(session: session, diameter: min(360, max(140, min(geo.size.width * 0.7, geo.size.height * 0.6))))
                status
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// What was heard and said, with the End button, filling the other side.
    private var conversation: some View {
        VStack(spacing: CBSpacing.xl) {
            Spacer(minLength: 0)
            captions
            Spacer(minLength: 0)
            endButton
                .padding(.bottom, CBSpacing.l)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var captions: some View {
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
        .frame(maxWidth: CBLayout.readableWidth)
        .frame(minHeight: 120, alignment: .top)
        .animation(CBMotion.fast, value: session.said)
    }

    private var endButton: some View {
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
    let diameter: CGFloat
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
                    .fill(RadialGradient(colors: [CBColors.accent.opacity(0.55), CBColors.accent.opacity(0)], center: .center, startRadius: diameter / 28, endRadius: diameter / 2))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(speakingSwell)
                Circle()
                    .fill(LinearGradient(colors: [CBColors.pearl, CBColors.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: diameter * 3 / 7, height: diameter * 3 / 7)
                    .scaleEffect(pulse)
                    .shadow(color: CBColors.accent.opacity(0.5), radius: diameter * 3 / 28)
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
