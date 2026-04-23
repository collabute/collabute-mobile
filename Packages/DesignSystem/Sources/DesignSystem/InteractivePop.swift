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

private struct InteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> EnablerController { EnablerController() }
    func updateUIViewController(_ uiViewController: EnablerController, context: Context) {}

    final class EnablerController: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            // Walk up to the closest UINavigationController (the SwiftUI host
            // wraps NavigationStack in one) and disable the gesture's delegate.
            // Without a delegate the gesture fires unconditionally — which is
            // exactly what we want when the nav bar is hidden.
            var nav: UINavigationController? = parent?.navigationController
            while nav == nil, let next = nav?.parent {
                nav = next.navigationController
            }
            (nav ?? findNavigationController(from: self))?
                .interactivePopGestureRecognizer?.delegate = nil
        }

        private func findNavigationController(from vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            if let nav = vc.navigationController { return nav }
            for child in vc.children {
                if let nav = findNavigationController(from: child) { return nav }
            }
            return nil
        }
    }
}
