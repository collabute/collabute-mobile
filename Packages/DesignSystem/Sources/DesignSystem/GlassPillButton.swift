import SwiftUI

/// Circular glass button for headers: a 38 pt disc with a 44 pt hit area.
/// VoiceOver reads `label`, or a name for the common symbols when no label
/// is given; a badge is read as its count.
public struct GlassPillButton: View {
    let systemImage: String
    let badge: Int
    let label: String?
    let action: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled

    public init(systemImage: String, badge: Int = 0, label: String? = nil, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.badge = badge
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CBColors.fg.opacity(isEnabled ? 0.85 : 0.35))
                .frame(width: 38, height: 38)
                .background {
                    if reduceTransparency { Circle().fill(CBColors.cardElev) }
                }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 14, minHeight: 14)
                            .background(CBColors.record, in: Capsule())
                            .offset(x: -4, y: 4)
                    }
                }
                .contentShape(.interaction, Circle().inset(by: -3))
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .glassEffect(reduceTransparency ? .identity : .regular.interactive(), in: .circle)
        .accessibilityLabel(label ?? Self.defaultLabel(for: systemImage))
        .accessibilityValue(badge > 0 ? "\(badge) new" : "")
    }

    nonisolated static func defaultLabel(for symbol: String) -> String {
        let base = symbol.replacingOccurrences(of: ".fill", with: "")
        switch base {
        case "magnifyingglass": return "Search"
        case "gearshape", "gear": return "Settings"
        case "bell", "bell.badge": return "Notifications"
        case "xmark", "xmark.circle": return "Close"
        case "chevron.left", "arrow.left": return "Back"
        case "ellipsis", "ellipsis.circle": return "More"
        case "plus", "plus.circle": return "Add"
        case "square.and.pencil": return "New"
        case "square.and.arrow.up": return "Share"
        case "clock.arrow.circlepath": return "History"
        case "line.3.horizontal.decrease", "line.3.horizontal.decrease.circle": return "Filter"
        case "trash": return "Delete"
        case "pencil": return "Edit"
        case "arrow.clockwise": return "Refresh"
        default:
            return base.split(separator: ".").first.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? symbol
        }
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
