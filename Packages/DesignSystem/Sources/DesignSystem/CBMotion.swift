import SwiftUI

public enum CBMotion {
    public static let press = Animation.interactiveSpring(
        response: 0.18,
        dampingFraction: 0.78,
        blendDuration: 0.06
    )

    public static let fast = Animation.interactiveSpring(
        response: 0.24,
        dampingFraction: 0.86,
        blendDuration: 0.08
    )

    public static let settle = Animation.interactiveSpring(
        response: 0.34,
        dampingFraction: 0.88,
        blendDuration: 0.10
    )

    public static let notice = Animation.interactiveSpring(
        response: 0.38,
        dampingFraction: 0.82,
        blendDuration: 0.10
    )
}

public struct CBPressButtonStyle: ButtonStyle {
    private let scale: CGFloat
    private let pressedOpacity: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(scale: CGFloat = 0.965, pressedOpacity: Double = 0.88) {
        self.scale = scale
        self.pressedOpacity = pressedOpacity
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(reduceMotion ? .linear(duration: 0.01) : CBMotion.press, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == CBPressButtonStyle {
    static func cbPress(scale: CGFloat = 0.965, pressedOpacity: Double = 0.88) -> CBPressButtonStyle {
        CBPressButtonStyle(scale: scale, pressedOpacity: pressedOpacity)
    }
}
