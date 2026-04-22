import SwiftUI
import DesignSystem

/// Live waveform visualization for the recording screen.
///
/// Mirrors the `LiveWaveform` design from the reference mockup:
/// - 32 bars, 4 pt wide, 4 pt gap, centered in a 180 pt canvas
/// - Heights driven by a sine wave + random noise
/// - Opacity fades toward the centre (0.3) and brightens at edges (0.8)
/// - Updates every 90 ms with an 80 ms ease-out transition
public struct WaveformVisualizer: View {
    public let isActive: Bool

    private let barCount = 32
    private let barWidth: CGFloat = 4
    private let barGap: CGFloat = 4

    @State private var heights: [CGFloat] = []
    @State private var timer: Timer?

    public init(isActive: Bool) {
        self.isActive = isActive
    }

    public var body: some View {
        HStack(spacing: barGap) {
            ForEach(0..<barCount, id: \.self) { i in
                let h = heights.indices.contains(i) ? heights[i] : 20
                RoundedRectangle(cornerRadius: 2)
                    .fill(CBColors.fg)
                    .frame(width: barWidth, height: h)
                    .opacity(barOpacity(for: i))
                    .animation(.easeOut(duration: 0.08), value: h)
            }
        }
        .frame(height: 180)
        .onAppear {
            initializeHeights()
            if isActive { startAnimating() }
        }
        .onDisappear {
            stopAnimating()
        }
        .onChange(of: isActive) { _, active in
            active ? startAnimating() : stopAnimating()
        }
    }

    /// Per-bar opacity: centre is dimmer (0.3), edges are brighter (0.8).
    private func barOpacity(for index: Int) -> Double {
        let center = Double(barCount - 1) / 2
        let distance = abs(Double(index) - center) / center
        return 0.3 + distance * 0.5
    }

    private func initializeHeights() {
        heights = (0..<barCount).map { _ in CGFloat.random(in: 20...40) }
    }

    private func startAnimating() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { _ in
            let time = Date().timeIntervalSince1970
            heights = (0..<barCount).map { i in
                let base = 20 + abs(sin(time * 5.5 + Double(i) * 0.5)) * 60
                let noise = CGFloat.random(in: 0...20)
                return min(base + Double(noise), 100)
            }
        }
    }

    private func stopAnimating() {
        timer?.invalidate()
        timer = nil
    }
}

#if DEBUG
#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        WaveformVisualizer(isActive: true)
    }
}
#endif
