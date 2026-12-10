import SwiftUI

/// Collabute Watch design tokens tuned for Apple Watch OLED displays:
/// true black canvas, signature night lavender, crimson record cue, mint confirmation.
enum WatchColors {
    static let bg = Color.black
    static let surface = Color(red: 0.10, green: 0.10, blue: 0.12)
    static let surfaceElevated = Color(red: 0.14, green: 0.13, blue: 0.17)
    static let stroke = Color.white.opacity(0.11)

    static let fg = Color(red: 0.94, green: 0.91, blue: 0.95)
    static let muted = Color(red: 0.64, green: 0.62, blue: 0.65)

    static let accent = Color(red: 0.706, green: 0.647, blue: 0.961)      // #B4A5F5
    static let accentDeep = Color(red: 0.420, green: 0.247, blue: 0.627)  // #6B3FA0
    static let onAccent = Color(red: 0.09, green: 0.07, blue: 0.16)

    static let record = Color(red: 0.937, green: 0.267, blue: 0.267)      // #EF4444
    static let success = Color(red: 0.525, green: 0.839, blue: 0.659)     // #86D6A8
    static let warning = Color(red: 0.902, green: 0.812, blue: 0.561)     // #E6CF8F
}

/// Organic, audio-reactive orb at the heart of Watch Flow.
/// Breathes gently at rest, blooms dynamically with voice amplitude while
/// listening, shimmers while cleaning up, and morphs into a crisp mint badge
/// when copied to the user's clipboard.
struct WatchAudioOrb: View {
    enum Mode: Equatable {
        case idle
        case working
        case listening
        case copied
        case failed
    }

    let mode: Mode
    let level: Double
    var size: CGFloat = 86

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion && mode != .listening)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let clamped = min(1, max(0, level))
            let breathe = mode == .idle ? (sin(t * 2.1) * 0.035) : 0
            let pulse = mode == .listening ? (0.06 + clamped * 0.28) : breathe
            let ringRotation = Angle.degrees((t * (mode == .working ? 110 : 34)).truncatingRemainder(dividingBy: 360))

            ZStack {
                // Soft ambient OLED halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [primaryColor.opacity(mode == .listening ? 0.42 : 0.22), .clear],
                            center: .center,
                            startRadius: size * 0.15,
                            endRadius: size * (0.78 + pulse * 0.6)
                        )
                    )
                    .frame(width: size * 1.55, height: size * 1.55)

                // Outer harmonic ripple while listening
                if mode == .listening || mode == .working {
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [
                                    primaryColor.opacity(0.05),
                                    primaryColor.opacity(0.65),
                                    secondaryColor.opacity(0.45),
                                    primaryColor.opacity(0.05),
                                ],
                                center: .center
                            ),
                            lineWidth: mode == .working ? 2.5 : 2
                        )
                        .frame(width: size * (1.14 + pulse * 0.45), height: size * (1.14 + pulse * 0.45))
                        .rotationEffect(ringRotation)
                }

                // Core glass sphere
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [primaryColor, secondaryColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size * (1 + pulse * 0.22), height: size * (1 + pulse * 0.22))
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                            .frame(width: size * (1 + pulse * 0.22), height: size * (1 + pulse * 0.22))
                    }
                    .shadow(color: primaryColor.opacity(0.45), radius: mode == .listening ? 16 : 8)

                // Crisp center glyph
                centerGlyph
            }
            .frame(width: size * 1.4, height: size * 1.32)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: mode)
        }
    }

    @ViewBuilder
    private var centerGlyph: some View {
        switch mode {
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(WatchColors.onAccent)
        case .working:
            ProgressView()
                .tint(WatchColors.onAccent)
        case .listening:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(WatchColors.onAccent)
                .frame(width: size * 0.26, height: size * 0.26)
        case .copied:
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(WatchColors.onAccent)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private var primaryColor: Color {
        switch mode {
        case .idle, .working: return WatchColors.accent
        case .listening: return Color(red: 0.79, green: 0.72, blue: 1.0)
        case .copied: return WatchColors.success
        case .failed: return WatchColors.record
        }
    }

    private var secondaryColor: Color {
        switch mode {
        case .idle, .working: return WatchColors.accentDeep
        case .listening: return WatchColors.accent
        case .copied: return Color(red: 0.25, green: 0.62, blue: 0.44)
        case .failed: return Color(red: 0.68, green: 0.14, blue: 0.14)
        }
    }
}

/// Studio-style live waveform meter for Watch meeting recording.
struct WatchWaveformBars: View {
    let level: Double
    let isActive: Bool
    var tint: Color = WatchColors.record

    private let weights: [Double] = [0.42, 0.72, 0.94, 0.62, 1.0, 0.76, 0.92, 0.68, 0.45]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isActive)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let clamped = min(1, max(0, level))
            HStack(alignment: .center, spacing: 4) {
                ForEach(Array(weights.enumerated()), id: \.offset) { idx, weight in
                    let wave = isActive ? (0.5 + 0.5 * sin(t * 7.5 + Double(idx) * 0.9)) : 0
                    let energy = isActive ? max(0.16, clamped * weight * (0.65 + 0.35 * wave) + 0.14 * wave) : 0.14
                    Capsule(style: .continuous)
                        .fill(tint.opacity(isActive ? 0.92 : 0.35))
                        .frame(width: 3.5, height: max(4, energy * 30))
                }
            }
            .frame(height: 32)
        }
    }
}

/// Compact OLED status badge (Live, Paused, Holding, Copied).
struct WatchStatusPill: View {
    let title: String
    let tint: Color
    var dot: Bool = true
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .bold))
            } else if dot {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.16), in: Capsule())
    }
}
