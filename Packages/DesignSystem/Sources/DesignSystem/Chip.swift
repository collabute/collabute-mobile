import SwiftUI

public struct Chip: View {
    public enum Tint { case muted, accent, success, warning, record, purple }

    let label: String
    let tint: Tint
    let systemImage: String?

    public init(_ label: String, tint: Tint = .muted, systemImage: String? = nil) {
        self.label = label
        self.tint = tint
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.cb(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(label)
        }
        .font(.cb(size: 11, weight: .semibold))
        .foregroundStyle(colors.fg)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(minHeight: 22)
        .background(colors.bg, in: Capsule())
        .overlay(Capsule().strokeBorder(colors.border, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    private struct Palette {
        let bg: Color; let fg: Color; let border: Color
    }

    private var colors: Palette {
        switch tint {
        case .muted:
            return Palette(bg: CBColors.fg.opacity(0.06), fg: CBColors.mutedStrong, border: CBColors.fg.opacity(0.08))
        case .accent:
            return Palette(bg: CBColors.accent.opacity(0.14), fg: CBTones.sky, border: CBColors.accent.opacity(0.3))
        case .success:
            return Palette(bg: CBColors.success.opacity(0.12), fg: CBColors.success, border: CBColors.success.opacity(0.3))
        case .warning:
            return Palette(bg: CBColors.warning.opacity(0.12), fg: CBColors.warning, border: CBColors.warning.opacity(0.3))
        case .record:
            return Palette(bg: CBColors.record.opacity(0.14), fg: CBColors.destructive, border: CBColors.record.opacity(0.3))
        case .purple:
            return Palette(bg: CBColors.purple.opacity(0.14), fg: CBTones.lavender, border: CBColors.purple.opacity(0.3))
        }
    }
}

#Preview("Chips") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack(spacing: 12) {
            Chip("Muted")
            Chip("Accent", tint: .accent)
            Chip("Ready", tint: .success, systemImage: "checkmark")
            Chip("Processing", tint: .warning)
            Chip("Recording", tint: .record, systemImage: "circle.fill")
            Chip("Premium", tint: .purple, systemImage: "sparkles")
        }
    }
    .preferredColorScheme(.dark)
}
