import SwiftUI
import DesignSystem

/// Live waveform driven by the mic level published by the capture service.
///
/// 32 bars drawn in one `Canvas`: a level change redraws a single layer
/// instead of diffing and animating 32 views. While active, a
/// `TimelineView` adds a gentle per-bar shimmer at up to 30 fps; it pauses
/// when inactive, and with Reduce Motion the bars only follow the level.
public struct WaveformVisualizer: View {
    public let isActive: Bool
    public let level: Double  // 0…1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barCount = 32
    private static let barWidth: CGFloat = 4
    private static let barGap: CGFloat = 4
    private static let minBarHeight: CGFloat = 4
    private static let maxBarHeight: CGFloat = 100

    public init(isActive: Bool, level: Double) {
        self.isActive = isActive
        self.level = level
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isActive || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { graphics, size in
                Self.draw(in: &graphics, size: size, level: isActive ? level : 0, time: reduceMotion ? nil : time)
            }
        }
        .frame(maxHeight: 180)
        .accessibilityHidden(true)
    }

    private static func draw(in graphics: inout GraphicsContext, size: CGSize, level: Double, time: Double?) {
        let l = max(0, min(1, level))
        let total = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
        let originX = (size.width - total) / 2
        let center = Double(barCount - 1) / 2
        for i in 0..<barCount {
            // Per-bar phase so the bars shimmer with the voice rather than
            // standing as one flat block.
            let jitter = time.map { 0.85 + 0.15 * sin($0 * 6 + Double(i) * 0.35) } ?? 1
            let tallest = min(maxBarHeight, size.height)
            let height = minBarHeight + CGFloat(l * jitter) * max(0, tallest - minBarHeight)
            let rect = CGRect(
                x: originX + CGFloat(i) * (barWidth + barGap),
                y: (size.height - height) / 2,
                width: barWidth,
                height: height
            )
            let distance = abs(Double(i) - center) / center
            let alpha = 0.35 + (1 - distance) * 0.55 * max(0.15, l)
            graphics.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(CBColors.fg.opacity(alpha)))
        }
    }
}

#if DEBUG
#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        WaveformVisualizer(isActive: true, level: 0.6)
    }
}
#endif
