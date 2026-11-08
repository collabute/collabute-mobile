import SwiftUI

public struct BigHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    public init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(CBColors.fg)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(CBColors.muted)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 10)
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
