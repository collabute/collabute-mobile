import SwiftUI
import UIKit

/// Re-enables iOS's standard edge-swipe-to-pop gesture on screens that hide
/// the navigation bar. SwiftUI disables it by default whenever you set
/// `.navigationBarHidden(true)` because the gesture is owned by the underlying
/// UINavigationController and assumes a visible back button.
///
/// Apply this once at the root inside each NavigationStack:
///
/// ```swift
/// NavigationStack { content }
///     .enableInteractiveSwipeBack()
/// ```
///
/// Implementation: walks up the responder chain to the host UINavigationController
/// and clears the gesture's delegate, which removes the only thing blocking
/// the gesture from firing on bar-hidden screens.
public extension View {
    func enableInteractiveSwipeBack() -> some View {
        background(InteractivePopEnabler())
    }
}

private struct InteractivePopEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> EnablerView { EnablerView() }
    func updateUIView(_ uiView: EnablerView, context: Context) {}

    /// A zero-sized, non-interactive UIView. Its only job is to find its
    /// host UINavigationController on first move-to-window and clear the
    /// gesture's delegate. We deliberately disable `isUserInteractionEnabled`
    /// so this background view cannot eat any touches that would otherwise
    /// reach SwiftUI Buttons in the foreground.
    final class EnablerView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let nav = findNavigationController(from: self) else { return }
            nav.interactivePopGestureRecognizer?.delegate = nil
        }

        private func findNavigationController(from view: UIView) -> UINavigationController? {
            var responder: UIResponder? = view.next
            while let r = responder {
                if let vc = r as? UIViewController {
                    if let nav = vc as? UINavigationController { return nav }
                    if let nav = vc.navigationController { return nav }
                }
                responder = r.next
            }
            return nil
        }
    }
}
