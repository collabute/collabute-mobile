import UIKit
import SwiftUI
import Realtime

/// `UIApplicationDelegateAdaptor` bridge for APNs callbacks. SwiftUI apps
/// don't receive these by default; the adaptor forwards `didRegisterForRemote…`
/// + `didFailToRegister…` through to `PushService`.
final class CollabuteAppDelegate: NSObject, UIApplicationDelegate {

    /// Set by `CollabuteApp` once the state-driven `PushService` is alive.
    /// `nonisolated(unsafe)` is accurate: writes happen on main during app
    /// init; reads happen on main inside the delegate callbacks.
    nonisolated(unsafe) static weak var pushService: PushService?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            await Self.pushService?.didRegister(deviceToken: deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            Self.pushService?.didFailToRegister(error: error)
        }
    }
}
