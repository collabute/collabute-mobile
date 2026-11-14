import SwiftUI

public enum CBTaskStatus: String, CaseIterable, Sendable {
    case todo        = "TODO"
    case inProgress  = "IN_PROGRESS"
    case inReview    = "IN_REVIEW"
    case done        = "DONE"

    public var label: String {
        switch self {
        case .todo: return "Todo"
        case .inProgress: return "In progress"
        case .inReview: return "In review"
        case .done: return "Done"
        }
    }
}

public struct StatusPuck: View {
    let status: CBTaskStatus
    let size: CGFloat

    public init(status: CBTaskStatus, size: CGFloat = 18) {
        self.status = status
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(ring, lineWidth: 1.5)
                .background(Circle().fill(fill))
                .frame(width: size, height: size)
            switch status {
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.55, weight: .heavy))
                    .foregroundStyle(CBColors.fg)
            case .inProgress:
                RoundedRectangle(cornerRadius: 1)
                    .fill(ring)
                    .frame(width: size * 0.45, height: 2)
            case .inReview:
                Circle()
                    .fill(ring)
                    .frame(width: size * 0.35, height: size * 0.35)
            case .todo:
                EmptyView()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.label)
    }

    private var ring: Color {
        switch status {
        case .todo: return CBColors.muted
        case .inProgress, .inReview: return CBColors.fgSoft
        case .done: return CBColors.success
        }
    }
    private var fill: Color {
        status == .done ? CBColors.success : .clear
    }
}

#Preview("StatusPuck") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        HStack(spacing: 16) {
            ForEach(CBTaskStatus.allCases, id: \.self) { s in
                VStack(spacing: 8) {
                    StatusPuck(status: s, size: 32)
                    Text(s.label)
                        .font(.cb(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
            }
        }
    }
    .preferredColorScheme(.dark)
}
