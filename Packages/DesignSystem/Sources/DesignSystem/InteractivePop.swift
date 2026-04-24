import SwiftUI

// Historical note — builds 7-16 shipped `enableInteractiveSwipeBack()`, a
// UIViewRepresentable that walked up the responder chain to the hosting
// UINavigationController and cleared the `interactivePopGestureRecognizer`
// delegate. It was needed because `.navigationBarHidden(true)` (the legacy
// UIKit-shim modifier) silently disables the edge-swipe gesture.
//
// Build 17 switched every screen from `.navigationBarHidden(true)` to
// `.toolbar(.hidden, for: .navigationBar)`, which is the documented iOS 16+
// way to hide the nav bar while preserving the swipe-back gesture. That
// made the enabler redundant.
//
// This file is intentionally empty rather than deleted so the previous
// `.enableInteractiveSwipeBack()` call sites don't resurface as compile
// errors during a rebase of older branches. If future work disables the
// gesture for some reason, restore the enabler from git history.
