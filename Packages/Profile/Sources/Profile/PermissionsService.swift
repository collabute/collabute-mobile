import Foundation
import Observation
import AVFoundation
import UIKit
import UserNotifications

/// Live read-through for each system permission the app needs: the
/// microphone for recording and notifications for reminders. The app reads
/// no calendar or contacts on the phone (calendars come from connectors), so
/// it never asks for them.
/// Published properties drive the Permissions screen; `refresh()` re-polls
/// system state after returning from iOS Settings.
@Observable
@MainActor
public final class PermissionsService {
    public enum Status: Sendable, Equatable {
        case granted, denied, notDetermined, restricted

        public var isGranted: Bool { self == .granted }
    }

    public private(set) var microphone: Status = .notDetermined
    public private(set) var notifications: Status = .notDetermined

    public init() {
        refresh()
    }

    // MARK: - Current status

    public func refresh() {
        microphone = Self.mappedMicrophone()
        Task { await refreshNotifications() }
    }

    private func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied:                                .denied
        case .notDetermined:                         .notDetermined
        @unknown default:                            .notDetermined
        }
    }

    // MARK: - Request

    public func requestMicrophone() async -> Bool {
        let granted = await AVAudioApplication.requestRecordPermission()
        microphone = granted ? .granted : .denied
        return granted
    }

    public func requestNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            await refreshNotifications()
            // The token reaches the gateway through the app delegate.
            #if !targetEnvironment(simulator)
            if granted { UIApplication.shared.registerForRemoteNotifications() }
            #endif
            return granted
        } catch {
            notifications = .denied
            return false
        }
    }

    // MARK: - Mapping helpers

    private static func mappedMicrophone() -> Status {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:       .granted
        case .denied:        .denied
        case .undetermined:  .notDetermined
        @unknown default:    .notDetermined
        }
    }
}
