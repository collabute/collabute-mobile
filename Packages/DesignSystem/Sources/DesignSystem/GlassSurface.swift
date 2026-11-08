import SwiftUI

/// Liquid-glass container. On iOS 26 uses the native `.glassEffect()` modifier.
/// Falls back to `.ultraThinMaterial` on older OS (should never trigger — min is iOS 26).
public struct GlassSurface<Content: View>: View {
    public enum Tint { case neutral, accent, warm }

    let radius: CGFloat
    let tint: Tint
    let content: Content

    public init(radius: CGFloat = CBRadius.l, tint: Tint = .neutral, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tintFill)
            }
            .glassEffect(.regular, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
            }
    }

    private var tintFill: Color {
        switch tint {
        case .neutral: return CBColors.card.opacity(0.55)
        case .accent:  return CBColors.accent.opacity(0.10)
        case .warm:    return Color(hex: 0x503c37).opacity(0.3)
        }
    }
}

#Preview("GlassSurface") {
    ZStack {
        LinearGradient(
            colors: [CBColors.accent, CBColors.purple, CBColors.bg],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ).ignoresSafeArea()

        VStack(spacing: 16) {
            GlassSurface(radius: CBRadius.l) {
                Text("Neutral glass surface")
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .padding(20)
            }
            GlassSurface(radius: CBRadius.m, tint: .accent) {
                Text("Accent tint")
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .padding(20)
            }
        }
        .padding(24)
    }
    .preferredColorScheme(.dark)
}
