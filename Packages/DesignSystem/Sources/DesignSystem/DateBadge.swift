import SwiftUI

public struct DateBadge: View {
    let date: Date

    public init(date: Date) {
        self.date = date
    }

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return f
    }()

    public var body: some View {
        VStack(spacing: 2) {
            Text(Self.monthFormatter.string(from: date).uppercased())
                .font(.cb(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(CBColors.muted)
            Text("\(Calendar.current.component(.day, from: date))")
                .font(.cb(size: 18, weight: .semibold))
                .foregroundStyle(CBColors.fg)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(width: 44, height: 48)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(CBColors.fg.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(date: .abbreviated, time: .omitted))
    }
}

#Preview("DateBadge") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        HStack(spacing: 12) {
            DateBadge(date: Date())
            DateBadge(date: Date().addingTimeInterval(-86400))
            DateBadge(date: Date().addingTimeInterval(-86400 * 7))
        }
    }
    .preferredColorScheme(.dark)
}
