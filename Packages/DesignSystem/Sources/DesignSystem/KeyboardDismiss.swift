import SwiftUI
import UIKit

public extension View {
    /// A tap anywhere on this view puts the keyboard away. Buttons and links
    /// inside it still get their taps.
    func dismissesKeyboardOnTap() -> some View {
        simultaneousGesture(TapGesture().onEnded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
    }
}
