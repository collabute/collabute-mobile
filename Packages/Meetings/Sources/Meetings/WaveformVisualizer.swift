import SwiftUI
import DesignSystem

/// Live waveform driven by the mic RMS level published by the capture service.
///
/// - 32 bars, 4 pt wide, 4 pt gap, centered in a 180 pt canvas
/// - Bar heights are recomputed every time `level` changes; SwiftUI animates
///   between the old and new heights via the per-bar `.animation` modifier
/// - When `isActive` is false the display decays to a flat idle line
///
/// Critically: heights are NOT driven by an internal `Timer` (an earlier
/// version was, and the closure captured `level` at start-time — once SwiftUI
/// re-rendered with a new `level` the timer kept reading the original captured
/// value, making the bars stay flat forever even while audio levels updated).
public struct WaveformVisualizer: View {
    public let isActive: Bool
    public let level: Double  // 0…1

    private let barCount = 32
    private let barWidth: CGFloat = 4
    private let barGap: CGFloat = 4
    private let minBarHeight: CGFloat = 4
    private let maxBarHeight: CGFloat = 100

    @State private var heights: [CGFloat]

    public init(isActive: Bool, level: Double) {
        self.isActive = isActive
        self.level = level
        _heights = State(initialValue: Array(repeating: 4, count: 32))
    }

    public var body: some View {
        HStack(spacing: barGap) {
            ForEach(0..<barCount, id: \.self) { i in
                let h = heights.indices.contains(i) ? heights[i] : minBarHeight
                RoundedRectangle(cornerRadius: 2)
                    .fill(barFill(for: i))
                    .frame(width: barWidth, height: max(minBarHeight, h))
                    .animation(.easeOut(duration: 0.12), value: h)
            }
        }
        .frame(height: 180)
        .onAppear { recompute() }
        .onChange(of: level) { _, _ in recompute() }
        .onChange(of: isActive) { _, active in
            if active { recompute() } else { decay() }
        }
    }

    /// Brighter when louder; falls off toward the edges so it reads as a shape.
    private func barFill(for index: Int) -> Color {
        let center = Double(barCount - 1) / 2
        let distance = abs(Double(index) - center) / center
        let alpha = 0.35 + (1.0 - distance) * 0.55 * max(0.15, level)
        return CBColors.fg.opacity(alpha)
    }

    private func recompute() {
        guard isActive else { decay(); return }
        let l = max(0, min(1, level))
        let t = Date().timeIntervalSince1970
        heights = (0..<barCount).map { i in
            // Per-bar phase offset so bars shimmer with voice energy rather
            // than rendering as a static bar chart at the same level.
            let phase = sin(t * 6 + Double(i) * 0.35)
            let jitter = CGFloat(0.85 + 0.15 * phase)
            return minBarHeight + CGFloat(l) * (maxBarHeight - minBarHeight) * jitter
        }
    }

    private func decay() {
        heights = Array(repeating: minBarHeight, count: barCount)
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
