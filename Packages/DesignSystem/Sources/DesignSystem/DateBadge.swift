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
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(CBColors.muted)
            Text("\(Calendar.current.component(.day, from: date))")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(CBColors.fg)
        }
        .frame(width: 40, height: 44)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                )
        )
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
