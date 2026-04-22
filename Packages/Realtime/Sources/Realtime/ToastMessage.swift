import Foundation
import SwiftUI
import DesignSystem

/// One transient toast pill shown at the top of the screen.
public struct ToastMessage: Identifiable, Sendable, Equatable {
    public enum Tint: Sendable { case accent, success, warning, danger }

    public let id: UUID
    public let icon: String
    public let title: String
    public let subtitle: String?
    public let tint: Tint
    public let tapTarget: TapTarget?
    public let duration: TimeInterval

    public init(
        icon: String,
        title: String,
        subtitle: String? = nil,
        tint: Tint = .accent,
        tapTarget: TapTarget? = nil,
        duration: TimeInterval = 4.0
    ) {
        self.id = UUID()
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.tapTarget = tapTarget
        self.duration = duration
    }
}

/// What the app should do if the user taps a toast.
public enum TapTarget: Sendable, Equatable {
    case meeting(id: String)
    case task(id: String)
    case inbox
    case url(URL)
}

public extension ToastMessage.Tint {
    var accent: Color {
        switch self {
        case .accent:  CBColors.accent
        case .success: CBColors.success
        case .warning: CBColors.warning
        case .danger:  CBColors.record
        }
    }
}
