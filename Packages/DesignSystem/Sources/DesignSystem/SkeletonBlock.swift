import SwiftUI

/// Shimmering placeholder used while content is loading.
///
/// Matches the system feel of macOS/iOS native skeletons — a low-opacity
/// rounded rectangle with a moving highlight band sweeping across.
public struct SkeletonBlock: View {
    public let height: CGFloat
    public let cornerRadius: CGFloat

    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(height: CGFloat = 14, cornerRadius: CGFloat = 4) {
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        GeometryReader { geo in
            let baseFill = CBColors.fg.opacity(0.06)
            let stroke = CBColors.fg.opacity(0.04)
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(stroke, lineWidth: 0.5)
                    )

                if !reduceMotion {
                    LinearGradient(
                        colors: [
                            CBColors.fg.opacity(0),
                            CBColors.fg.opacity(0.10),
                            CBColors.fg.opacity(0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.4)
                    .offset(x: phase * geo.size.width)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    phase = 1.4
                }
            }
            .onDisappear {
                var stop = Transaction()
                stop.disablesAnimations = true
                withTransaction(stop) { phase = -1 }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview {
    VStack(alignment: .leading, spacing: 12) {
        SkeletonBlock(height: 28, cornerRadius: 6).frame(maxWidth: 220)
        SkeletonBlock(height: 14, cornerRadius: 4)
        SkeletonBlock(height: 14, cornerRadius: 4).frame(maxWidth: 280)
    }
    .padding(20)
    .background(Color.black)
}
#endif
