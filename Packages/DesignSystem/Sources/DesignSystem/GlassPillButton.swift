import SwiftUI

/// 38×38 circular glass pill button — used in nav bars.
public struct GlassPillButton: View {
    let systemImage: String
    let badge: Int
    let action: () -> Void

    public init(systemImage: String, badge: Int = 0, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.badge = badge
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.cb(size: 17, weight: .medium))
                .foregroundStyle(CBColors.fg.opacity(0.85))
                .frame(width: 38, height: 38)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.cb(size: 9, weight: .bold))
                            .foregroundStyle(CBColors.fg)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 14, minHeight: 14)
                            .background(CBColors.record, in: Capsule())
                            .offset(x: -4, y: 4)
                    }
                }
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .glassEffect(.regular.interactive(), in: .circle)
    }
}

#Preview("GlassPillButton") {
    ZStack {
        LinearGradient(colors: [CBColors.accent.opacity(0.5), CBColors.bg], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        HStack(spacing: 12) {
            GlassPillButton(systemImage: "chevron.left", action: {})
            GlassPillButton(systemImage: "magnifyingglass", action: {})
            GlassPillButton(systemImage: "bell.fill", badge: 3, action: {})
            GlassPillButton(systemImage: "ellipsis", action: {})
        }
    }
    .preferredColorScheme(.dark)
}
