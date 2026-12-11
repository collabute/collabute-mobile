import SwiftUI

/// Collabute Watch design tokens tuned for Apple Watch OLED displays:
/// true black canvas, crisp card surfaces, signature lavender accent, crimson record cue, mint success.
enum WatchColors {
    static let bg = Color.black
    static let surface = Color(red: 0.11, green: 0.11, blue: 0.13)
    static let surfaceElevated = Color(red: 0.15, green: 0.14, blue: 0.19)
    static let stroke = Color.white.opacity(0.12)

    static let fg = Color(red: 0.95, green: 0.93, blue: 0.97)
    static let muted = Color(red: 0.63, green: 0.61, blue: 0.66)

    static let accent = Color(red: 0.706, green: 0.647, blue: 0.961)      // #B4A5F5
    static let accentDeep = Color(red: 0.420, green: 0.247, blue: 0.627)  // #6B3FA0
    static let onAccent = Color(red: 0.08, green: 0.06, blue: 0.14)

    static let record = Color(red: 0.937, green: 0.267, blue: 0.267)      // #EF4444
    static let success = Color(red: 0.525, green: 0.839, blue: 0.659)     // #86D6A8
    static let warning = Color(red: 0.902, green: 0.812, blue: 0.561)     // #E6CF8F
}

/// Compact, strictly bounded audio-reactive orb for Watch Flow.
/// Never overflows its container bounds so it never clips against watchOS bezels or toolbars.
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
    var size: CGFloat = 64

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shouldAnimate = !reduceMotion && (mode == .listening || mode == .working)
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let clamped = min(1, max(0, level))
            let ringScale = mode == .listening ? (1.0 + clamped * 0.22) : 1.0
            let rotation = Angle.degrees((t * 110).truncatingRemainder(dividingBy: 360))
            let outerBox = size * 1.28

            ZStack {
                if mode == .listening {
                    Circle()
                        .fill(primaryColor.opacity(0.20 + clamped * 0.22))
                        .frame(width: size * ringScale * 1.18, height: size * ringScale * 1.18)
                }

                if mode == .working {
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [
                                    primaryColor.opacity(0.08),
                                    primaryColor.opacity(0.85),
                                    secondaryColor.opacity(0.35),
                                    primaryColor.opacity(0.08),
                                ],
                                center: .center
                            ),
                            lineWidth: 2.5
                        )
                        .frame(width: size * 1.16, height: size * 1.16)
                        .rotationEffect(rotation)
                }

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [primaryColor, secondaryColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    }

                centerGlyph
            }
            .frame(width: outerBox, height: outerBox)
            .animation(.easeOut(duration: 0.12), value: mode)
        }
    }

    @ViewBuilder
    private var centerGlyph: some View {
        switch mode {
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(WatchColors.onAccent)
        case .working:
            ProgressView()
                .tint(WatchColors.onAccent)
        case .listening:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(WatchColors.onAccent)
                .frame(width: size * 0.28, height: size * 0.28)
        case .copied:
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.40, weight: .bold))
                .foregroundStyle(WatchColors.onAccent)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: size * 0.40, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private var primaryColor: Color {
        switch mode {
        case .idle, .working: return WatchColors.accent
        case .listening: return Color(red: 0.78, green: 0.72, blue: 1.0)
        case .copied: return WatchColors.success
        case .failed: return WatchColors.record
        }
    }

    private var secondaryColor: Color {
        switch mode {
        case .idle, .working: return WatchColors.accentDeep
        case .listening: return WatchColors.accent
        case .copied: return Color(red: 0.24, green: 0.62, blue: 0.44)
        case .failed: return Color(red: 0.68, green: 0.14, blue: 0.14)
        }
    }
}

/// Live audio meter bars driven directly by the microphone RMS level.
struct WatchWaveformBars: View {
    let level: Double
    let isActive: Bool
    var tint: Color = WatchColors.record

    private let weights: [Double] = [0.42, 0.72, 0.94, 0.62, 1.0, 0.76, 0.92, 0.68, 0.45]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isActive)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let clamped = min(1, max(0, level))
            HStack(alignment: .center, spacing: 4) {
                ForEach(Array(weights.enumerated()), id: \.offset) { idx, weight in
                    let wave = isActive ? (0.5 + 0.5 * sin(t * 7.5 + Double(idx) * 0.9)) : 0
                    let energy = isActive ? max(0.14, clamped * weight * (0.65 + 0.35 * wave) + 0.08 * wave) : 0.14
                    Capsule(style: .continuous)
                        .fill(tint.opacity(isActive ? 0.92 : 0.35))
                        .frame(width: 3.5, height: max(4, energy * 26))
                }
            }
            .frame(height: 28)
        }
    }
}

/// Compact OLED status badge (Live, Paused, Uploading, Copied).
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

/// Shared layout scale for the full-screen Watch modes (Flow, recording).
enum WatchLayout {
    static let spaceS: CGFloat = 4
    static let spaceM: CGFloat = 8
    static let buttonHeight: CGFloat = 36
}

/// The one primary action at the bottom of a full-screen mode. Capsule so its
/// ends follow the display corners; answers Double Tap.
struct WatchPrimaryButton: View {
    let title: String
    var systemImage: String?
    var tint: Color = WatchColors.accent
    var foreground: Color = WatchColors.onAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: WatchLayout.spaceS) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: WatchLayout.buttonHeight)
            .foregroundStyle(foreground)
            .background(tint, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .handGestureShortcut(.primaryAction)
    }
}

/// Round secondary action that sits beside the primary one.
struct WatchCircleButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(WatchColors.fg)
                .frame(width: WatchLayout.buttonHeight, height: WatchLayout.buttonHeight)
                .background(WatchColors.surfaceElevated, in: Circle())
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
