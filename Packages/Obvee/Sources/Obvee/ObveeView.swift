import DesignSystem
import SwiftUI

/// Talking to Obvee: a full-screen conversation on the night field. An orb
/// that breathes with the voice, what you said, what Obvee is saying, End.
public struct ObveeView: View {
    @Bindable var session: ObveeSession
    @Environment(\.dismiss) private var dismiss
    @State private var pulse: CGFloat = 1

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
                orb
                Text(statusLine)
                    .font(.cb(size: 14, weight: .medium))
                    .foregroundStyle(CBColors.mutedStrong)
                    .contentTransition(.opacity)

                VStack(spacing: CBSpacing.m) {
                    if !session.heard.isEmpty {
                        Text(session.heard)
                            .font(.cb(size: 15))
                            .foregroundStyle(CBColors.muted)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }
                    if !session.said.isEmpty {
                        Text(session.said)
                            .font(.cbDisplay(size: 20, weight: .regular))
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
                        .padding(.vertical, CBSpacing.m)
                        .background(CBColors.fg, in: Capsule())
                }
                .padding(.bottom, CBSpacing.xxl)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if !session.phase.isLive { await session.start() }
            // The orb follows the mic.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                let target: CGFloat = 1 + CGFloat(min(session.level, 1)) * 0.35
                withAnimation(.easeOut(duration: 0.12)) { pulse = target }
            }
        }
        .onChange(of: session.phase) { _, phase in
            if case .ended(nil) = phase { dismiss() }
        }
    }

    private var orb: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [CBColors.accent.opacity(0.55), CBColors.accent.opacity(0)], center: .center, startRadius: 10, endRadius: 140))
                .frame(width: 280, height: 280)
                .scaleEffect(session.phase == .speaking ? 1.08 : pulse)
            Circle()
                .fill(LinearGradient(colors: [CBColors.pearl, CBColors.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 120, height: 120)
                .scaleEffect(pulse)
                .shadow(color: CBColors.accent.opacity(0.5), radius: 30)
            if session.phase == .working || session.phase == .connecting {
                ProgressView().controlSize(.large).tint(CBColors.bg)
            }
        }
        .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: session.phase == .speaking)
        .accessibilityHidden(true)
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
