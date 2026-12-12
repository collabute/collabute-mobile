import SwiftUI

public struct BigHeader<Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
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
        VStack(alignment: .leading, spacing: CBSpacing.xs) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: CBSpacing.s))
                : AnyLayout(HStackLayout(spacing: CBSpacing.s))
            layout {
                Text(title)
                    .font(CBTypography.largeTitle)
                    .tracking(-0.5)
                    .foregroundStyle(ink)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if !(trailing is EmptyView) {
                    HStack(spacing: CBSpacing.s) { trailing }
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(CBTypography.subhead)
                    .foregroundStyle(inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, CBSpacing.l)
        .padding(.bottom, CBSpacing.l)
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
        .padding(.horizontal, CBSpacing.page)
    }
    .preferredColorScheme(.dark)
}
