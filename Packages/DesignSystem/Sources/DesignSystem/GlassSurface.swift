import SwiftUI

/// Liquid-glass container using the native `.glassEffect()`. With Reduce
/// Transparency on it becomes an opaque card, so text on it never depends on
/// what is behind it.
public struct GlassSurface<Content: View>: View {
    public enum Tint { case neutral, accent, warm }

    let radius: CGFloat
    let tint: Tint
    let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    public init(radius: CGFloat = CBRadius.l, tint: Tint = .neutral, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if reduceTransparency {
                content
                    .background(tintFill, in: shape)
                    .background(CBColors.card, in: shape)
            } else {
                content
                    .background(tintFill, in: shape)
                    .glassEffect(.regular, in: .rect(cornerRadius: radius))
            }
        }
        .overlay {
            shape.strokeBorder(contrast == .increased ? CBColors.hairStrong : CBColors.fg.opacity(0.06), lineWidth: contrast == .increased ? 1 : 0.5)
        }
    }

    private var tintFill: Color {
        switch tint {
        case .neutral: return CBColors.card.opacity(reduceTransparency ? 1 : 0.55)
        case .accent:  return CBColors.accent.opacity(0.10)
        case .warm:    return CBTones.peach.opacity(0.10)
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
