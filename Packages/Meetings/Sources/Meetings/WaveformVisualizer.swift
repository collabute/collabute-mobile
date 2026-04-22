import SwiftUI
import DesignSystem

/// Live waveform driven by the mic RMS level published by the capture service.
///
/// - 32 bars, 4 pt wide, 4 pt gap, centered in a 180 pt canvas
/// - Bar heights smoothly interpolate toward the current mic level, with a
///   gentle per-bar phase offset so the display looks alive without being fake
/// - When `isActive` is false the display decays to a flat idle line
public struct WaveformVisualizer: View {
    public let isActive: Bool
    public let level: Double  // 0…1

    private let barCount = 32
    private let barWidth: CGFloat = 4
    private let barGap: CGFloat = 4
    private let minBarHeight: CGFloat = 4
    private let maxBarHeight: CGFloat = 100

    @State private var heights: [CGFloat] = []
    @State private var timer: Timer?

    public init(isActive: Bool, level: Double) {
        self.isActive = isActive
        self.level = level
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
        .onAppear {
            heights = Array(repeating: minBarHeight, count: barCount)
            if isActive { startAnimating() }
        }
        .onDisappear { stopAnimating() }
        .onChange(of: isActive) { _, active in
            active ? startAnimating() : stopAnimating()
        }
    }

    /// Brighter when louder; falls off toward the edges so it reads as a shape.
    private func barFill(for index: Int) -> Color {
        let center = Double(barCount - 1) / 2
        let distance = abs(Double(index) - center) / center
        let alpha = 0.35 + (1.0 - distance) * 0.55 * max(0.15, level)
        return CBColors.fg.opacity(alpha)
    }

    private func startAnimating() {
        guard timer == nil else { return }
        // 16 FPS is plenty for a meter; avoids fighting the 30 Hz level stream.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 16, repeats: true) { _ in
            let currentLevel = CGFloat(max(0, min(1, level)))
            let time = Date().timeIntervalSince1970
            heights = (0..<barCount).map { i in
                // Phase offset per bar so bars shimmer in sync with voice
                // energy without being a pure static bar chart.
                let phase = sin(time * 6 + Double(i) * 0.35)
                let jitter = CGFloat(0.85 + 0.15 * phase)
                let target = minBarHeight + currentLevel * (maxBarHeight - minBarHeight) * jitter
                return target
            }
        }
    }

    private func stopAnimating() {
        timer?.invalidate()
        timer = nil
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
