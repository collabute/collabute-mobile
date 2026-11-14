import UIKit

// Restores the iOS swipe-back gestures on screens that hide the navigation
// bar via `.toolbar(.hidden, for: .navigationBar)`.
//
// UIKit installs a default delegate on both
// `interactivePopGestureRecognizer` (edge swipe) and, in iOS 26+,
// `interactiveContentPopGestureRecognizer` (content-area swipe) that returns
// false from `gestureRecognizerShouldBegin` whenever no visible back button
// is present — so hiding the nav bar by any API disables both gestures.
//
// Apple's iOS 26 docs state the new content-area gesture is meant to work
// even with a hidden back button, but only when its delegate doesn't gate
// on bar visibility. We install a delegate that simply checks for a
// poppable stack, restoring both gestures app-wide. A swipe that starts
// while a push or pop is still animating corrupts the stack (frozen screen),
// so it waits for the transition to finish.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    open override func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
        interactiveContentPopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1 && transitionCoordinator == nil
    }
}
