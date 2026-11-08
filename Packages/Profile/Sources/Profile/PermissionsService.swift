import Foundation
import Observation
import AVFoundation
import UserNotifications
import EventKit
import Contacts

/// Live read-through for each system permission the app needs.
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
    public private(set) var calendar: Status = .notDetermined
    public private(set) var contacts: Status = .notDetermined

    public init() {
        refresh()
    }

    // MARK: - Current status

    public func refresh() {
        microphone = Self.mappedMicrophone()
        calendar   = Self.mappedCalendar()
        contacts   = Self.mappedContacts()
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
        let granted: Bool = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) }
        }
        microphone = granted ? .granted : .denied
        return granted
    }

    public func requestNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            await refreshNotifications()
            return granted
        } catch {
            notifications = .denied
            return false
        }
    }

    public func requestCalendar() async -> Bool {
        let store = EKEventStore()
        do {
            let granted = try await store.requestFullAccessToEvents()
            calendar = granted ? .granted : .denied
            return granted
        } catch {
            calendar = .denied
            return false
        }
    }

    public func requestContacts() async -> Bool {
        let store = CNContactStore()
        do {
            let granted = try await store.requestAccess(for: .contacts)
            contacts = granted ? .granted : .denied
            return granted
        } catch {
            contacts = .denied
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

    private static func mappedCalendar() -> Status {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:  .granted
        case .writeOnly:                .granted    // treat as granted for our usage
        case .denied:                   .denied
        case .notDetermined:            .notDetermined
        case .restricted:               .restricted
        @unknown default:               .notDetermined
        }
    }

    private static func mappedContacts() -> Status {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited:  .granted
        case .denied:                .denied
        case .notDetermined:         .notDetermined
        case .restricted:            .restricted
        @unknown default:            .notDetermined
        }
    }
}
