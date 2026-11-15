import SwiftUI

/// Widths for screens that grow past a phone: the inner display of iPhone Duo,
/// landscape, and a resized window in iPhone Mirroring.
public enum CBLayout {
    /// A column of reading: chat, notes, transcripts.
    public static let readableWidth: CGFloat = 680
    /// Settings, forms and other rows of controls.
    public static let formWidth: CGFloat = 600
    /// The leading column of a two-column screen.
    public static let sidebarWidth: CGFloat = 360
    /// The narrowest container that fits two columns side by side.
    public static let twoColumnMinWidth: CGFloat = 700
}

public extension View {
    /// Caps the width and centres the result, so text and controls don't
    /// stretch across a wide display. Narrower containers are unaffected.
    func cbReadableWidth(_ maxWidth: CGFloat = CBLayout.readableWidth, alignment: Alignment = .center) -> some View {
        frame(maxWidth: maxWidth, alignment: alignment)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}
