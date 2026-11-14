import SwiftUI

public struct BigHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let ink: Color
    let inkMuted: Color
    let trailing: Trailing

    /// `ink` and `inkMuted` let the header sit on a landscape (see `CBDayPhase.ink`).
    public init(
        _ title: String,
        subtitle: String? = nil,
        ink: Color = CBColors.fg,
        inkMuted: Color = CBColors.muted,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.ink = ink
        self.inkMuted = inkMuted
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(CBTypography.largeTitle)
                    .tracking(-0.5)
                    .foregroundStyle(ink)
                if let subtitle {
                    Text(subtitle)
                        .font(CBTypography.subhead)
                        .foregroundStyle(inkMuted)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing }
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }
}

#Preview("BigHeader") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack {
            BigHeader("Meetings", subtitle: "6 this week · 2 today") {
                GlassPillButton(systemImage: "magnifyingglass", action: {})
                GlassPillButton(systemImage: "gearshape", action: {})
            }
            Spacer()
        }
    }
    .preferredColorScheme(.dark)
}
