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
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(label)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(colors.fg)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(colors.bg, in: Capsule())
        .overlay(Capsule().strokeBorder(colors.border, lineWidth: 0.5))
    }

    private struct Palette {
        let bg: Color; let fg: Color; let border: Color
    }

    private var colors: Palette {
        switch tint {
        case .muted:
            return Palette(bg: .white.opacity(0.06), fg: CBColors.mutedStrong, border: .white.opacity(0.08))
        case .accent:
            return Palette(bg: CBColors.accent.opacity(0.14), fg: Color(hex: 0x7fb3f2), border: CBColors.accent.opacity(0.3))
        case .success:
            return Palette(bg: CBColors.success.opacity(0.12), fg: Color(hex: 0x4ade80), border: CBColors.success.opacity(0.3))
        case .warning:
            return Palette(bg: CBColors.warning.opacity(0.12), fg: Color(hex: 0xfbbf24), border: CBColors.warning.opacity(0.3))
        case .record:
            return Palette(bg: CBColors.record.opacity(0.14), fg: Color(hex: 0xfca5a5), border: CBColors.record.opacity(0.3))
        case .purple:
            return Palette(bg: CBColors.purple.opacity(0.14), fg: Color(hex: 0xc4b5fd), border: CBColors.purple.opacity(0.3))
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
