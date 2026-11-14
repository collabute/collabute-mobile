import SwiftUI

private let avatarPalette: [Color] = CBTones.speakers

public struct Avatar: View {
    let name: String
    let size: CGFloat
    let seed: Int

    public init(name: String, size: CGFloat = 24, seed: Int = 0) {
        self.name = name
        self.size = size
        self.seed = seed
    }

    private var initials: String {
        let parts = name.split(separator: " ")
        let pick = parts.prefix(2).compactMap { $0.first }
        return String(pick).uppercased().nilIfEmpty ?? "·"
    }

    public var body: some View {
        // Swift's `%` preserves the sign of the dividend, so seed.hashValue
        // can land on a negative index and trap. Use unsigned magnitude.
        let idx = Int(seed.magnitude % UInt(avatarPalette.count))
        return Text(initials)
            .font(.cb(size: size * 0.38, weight: .semibold))
            .dynamicTypeSize(.large)
            .minimumScaleFactor(0.6)
            .foregroundStyle(avatarPalette[idx])
            .frame(width: size, height: size)
            .background(avatarPalette[idx].opacity(0.18), in: Circle())
            .background(CBColors.cardElev, in: Circle())
            .overlay(Circle().strokeBorder(CBColors.bg, lineWidth: 1.5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
    }
}

public struct AvatarStack: View {
    let names: [String]
    let max: Int
    let size: CGFloat

    public init(names: [String], max: Int = 3, size: CGFloat = 22) {
        self.names = names
        self.max = max
        self.size = size
    }

    public var body: some View {
        let visible = Array(names.prefix(max).enumerated())
        let extra = names.count - visible.count

        HStack(spacing: -(size * 0.35)) {
            ForEach(visible, id: \.offset) { idx, n in
                Avatar(name: n, size: size, seed: idx).zIndex(Double(10 - idx))
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.cb(size: size * 0.34, weight: .semibold))
                    .dynamicTypeSize(.large)
                    .foregroundStyle(CBColors.mutedStrong)
                    .frame(width: size, height: size)
                    .background(CBColors.cardElev, in: Circle())
                    .overlay(Circle().strokeBorder(CBColors.bg, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ListFormatter.localizedString(byJoining: names.count > visible.count ? names.prefix(max) + ["\(extra) more"] : names))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

#Preview("Avatars") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Avatar(name: "Maya Cho", size: 32)
                Avatar(name: "Jordan Reyes", size: 32, seed: 1)
                Avatar(name: "Ravi Patel", size: 32, seed: 2)
            }
            AvatarStack(names: ["Maya Cho", "Jordan Reyes", "Ravi Patel", "Priya Shah", "Sam Lee"])
        }
    }
    .preferredColorScheme(.dark)
}
