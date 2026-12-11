import Audio
import Auth
import Flow
import Foundation
import Meetings
import Observation
import os
import Profile
import UIKit
import UserNotifications
import WatchConnectivity
import WatchSync

private let watchBridgeLog = Logger(subsystem: "com.collabute.mobile", category: "watch.bridge")

/// Bridges Collabute on iPhone with the paired Apple Watch app:
/// - Pushes signed-in credentials, recording options, voice consent, upcoming
///   calendar events, and active iPhone recording state to the Watch.
/// - Receives Flow dictations from the Watch and copies them to the iPhone /
///   Universal Clipboard (with background-queue fallback + notification).
/// - Refreshes Watch access tokens on demand and refreshes Meetings when a
///   Watch recording starts or finishes.
/// - Handles remote Pause/Resume/Stop controls from the Watch for an active
///   iPhone recording.
@MainActor
@Observable
final class WatchCompanionBridge: NSObject {
    private let auth: AuthService
    private let flow: FlowController
    private let prefs: SettingsPrefs
    private let storesProvider: () -> AccountStores
    private let deduplicator = WatchDeliveryDeduplicator()
    private var lastPushedContext: WatchAuthContext?

    /// Currently active iPhone recording session, if any (for two-way wrist sync).
    weak var activeRecording: RecordingSession? {
        didSet { syncContext() }
    }

    init(
        auth: AuthService,
        flow: FlowController,
        prefs: SettingsPrefs,
        storesProvider: @escaping () -> AccountStores
    ) {
        self.auth = auth
        self.flow = flow
        self.prefs = prefs
        self.storesProvider = storesProvider
        super.init()
        activateIfSupported()
    }

    private func activateIfSupported() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// Pushes the latest auth, recording options, upcoming events, and active
    /// recording snapshot to the Watch when paired and installed.
    func syncContext(force: Bool = false) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }

        let context = buildContext()
        if !force, context == lastPushedContext { return }
        lastPushedContext = context

        do {
            let wire = try WatchWire.encode(context, kind: .authContext)
            try session.updateApplicationContext(wire)
            watchBridgeLog.info("pushed context to watch (signedIn=\(context.isSignedIn), upcoming=\(context.upcomingEvents.count))")
        } catch {
            watchBridgeLog.warning("updateApplicationContext failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Refreshes the access token first if needed, then pushes a fresh context.
    func syncFreshContext() async {
        if case .signedIn = auth.state {
            _ = await auth.validAccessToken()
        }
        syncContext(force: true)
    }

    private func buildContext() -> WatchAuthContext {
        let stores = storesProvider()
        switch auth.state {
        case .signedIn(let user):
            let events = stores.upcoming.upcoming.prefix(8).map { event in
                WatchUpcomingEvent(
                    id: event.id,
                    title: event.title.isEmpty ? "Untitled meeting" : event.title,
                    startTime: event.startTime,
                    endTime: event.endTime,
                    meetingUrl: event.meetingUrl,
                    attendeeCount: event.attendees.count
                )
            }
            let active: WatchActivePhoneRecording? = activeRecording.flatMap { rec in
                switch rec.state {
                case .recording, .paused:
                    return WatchActivePhoneRecording(
                        meetingId: rec.meetingId,
                        title: rec.calendarEvent?.title ?? "Meeting",
                        startedAt: rec.startedAt ?? .now,
                        isPaused: rec.state == .paused
                    )
                default:
                    return nil
                }
            }
            return WatchAuthContext(
                isSignedIn: true,
                userId: user.id,
                userName: user.name,
                userEmail: user.email,
                organizationId: user.organizationId,
                organizationName: user.organizationName,
                accessToken: auth.currentAccessToken(),
                accessTokenExpiresAt: auth.currentAccessTokenExpiry(),
                voiceConsentGranted: VoiceConsent.shared.isGranted,
                recordingOptions: WatchRecordingOptions(
                    autoTranscribe: prefs.autoTranscribe,
                    diarize: prefs.diarize,
                    hiFi: prefs.hiFi,
                    autoSummary: prefs.autoSummary,
                    extractActions: prefs.extractActions,
                    pushTasks: prefs.pushTasks
                ),
                upcomingEvents: Array(events),
                activePhoneRecording: active,
                updatedAt: .now
            )
        case .signedOut, .signingIn, .restoring, .sessionExpired:
            return .signedOut()
        }
    }

    /// Set when a Watch dictation couldn't be copied in the background and
    /// notifications were never asked for: the "tap to copy" alert needs them.
    private var askForNotificationsWhenActive = false

    /// Call when the app comes to the front. Right after the user used Flow on
    /// their Watch, asks for notifications so the next background dictation
    /// can show its "tap to copy" alert.
    func appBecameActive() {
        guard askForNotificationsWhenActive else { return }
        askForNotificationsWhenActive = false
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
            #if !targetEnvironment(simulator)
            if granted { UIApplication.shared.registerForRemoteNotifications() }
            #endif
        }
    }

    // MARK: - Incoming handling

    private func handleIncoming(_ payload: [String: Any]) async -> [String: Any]? {
        guard let kind = WatchWire.kind(of: payload) else { return nil }
        switch kind {
        case .flowDelivery:
            guard let delivery = WatchWire.decode(WatchFlowDelivery.self, from: payload, expectedKind: .flowDelivery) else {
                return nil
            }
            let copied: Bool
            if deduplicator.claim(delivery.id) {
                copied = flow.receiveFromWatch(text: delivery.text)
                watchBridgeLog.info("received watch dictation (\(delivery.text.count) chars, copied=\(copied))")
            } else {
                copied = flow.pendingCopy == nil
            }
            var alertPosted: Bool?
            if !copied {
                // iOS blocks clipboard writes from the background, so the copy
                // waits for a tap on the alert (or the app coming forward).
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                let allowed = status == .authorized || status == .provisional || status == .ephemeral
                alertPosted = allowed
                if status == .notDetermined { askForNotificationsWhenActive = true }
            }
            let reply = WatchClipboardResult(deliveryId: delivery.id, copiedImmediately: copied, alertPosted: alertPosted)
            return try? WatchWire.encode(reply, kind: .clipboardResult)

        case .meetingEvent:
            guard let event = WatchWire.decode(WatchMeetingEvent.self, from: payload, expectedKind: .meetingEvent) else {
                return nil
            }
            watchBridgeLog.info("watch meeting event: \(event.kind.rawValue, privacy: .public)")
            let meetings = storesProvider().meetings
            Task { await meetings.refresh() }
            return nil

        case .remoteCommand:
            guard let command = WatchWire.decode(WatchRemoteCommand.self, from: payload, expectedKind: .remoteCommand) else {
                return nil
            }
            switch command {
            case .refreshToken:
                let fresh = await auth.validAccessToken()
                let isSignedIn: Bool
                if case .signedIn = auth.state { isSignedIn = true } else { isSignedIn = false }
                let reply = WatchTokenReply(
                    accessToken: fresh,
                    expiresAt: auth.currentAccessTokenExpiry(),
                    isSignedIn: isSignedIn
                )
                syncContext(force: true)
                return try? WatchWire.encode(reply, kind: .tokenReply)

            case .requestContext:
                await syncFreshContext()
                return try? WatchWire.encode(buildContext(), kind: .authContext)

            case .pausePhoneRecording:
                if activeRecording?.state == .recording {
                    await activeRecording?.togglePause()
                }
                syncContext(force: true)
                return nil

            case .resumePhoneRecording:
                if activeRecording?.state == .paused {
                    await activeRecording?.togglePause()
                }
                syncContext(force: true)
                return nil

            case .stopPhoneRecording:
                activeRecording?.stop(save: true)
                syncContext(force: true)
                return nil
            }

        case .authContext, .clipboardResult, .tokenReply:
            return nil
        }
    }
}

/// Bridges WatchConnectivity's non-Sendable dictionary + reply closure into Swift 6 concurrency.
private final class WireBox: @unchecked Sendable {
    let payload: [String: Any]
    let reply: (([String: Any]) -> Void)?

    init(_ payload: [String: Any], reply: (([String: Any]) -> Void)? = nil) {
        self.payload = payload
        self.reply = reply
    }
}

extension WatchCompanionBridge: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        if let error {
            watchBridgeLog.warning("WCSession activation error: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard activationState == .activated else { return }
        Task { @MainActor [weak self] in
            await self?.syncFreshContext()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            await self?.syncFreshContext()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let box = WireBox(message)
        Task { @MainActor [weak self] in
            _ = await self?.handleIncoming(box.payload)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        let box = WireBox(message, reply: replyHandler)
        Task { @MainActor [weak self] in
            let response = await self?.handleIncoming(box.payload) ?? [:]
            box.reply?(response)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let box = WireBox(userInfo)
        Task { @MainActor [weak self] in
            _ = await self?.handleIncoming(box.payload)
        }
    }
}
