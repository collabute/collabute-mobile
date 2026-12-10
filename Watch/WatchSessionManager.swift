import Audio
import Foundation
import MeetingsCore
import Networking
import Observation
import os
import WatchConnectivity
import WatchSync

private let watchSessionLog = Logger(subsystem: "com.collabute.mobile.watchkitapp", category: "session")

/// Owns the Apple Watch's connection to the paired iPhone, secure Keychain
/// token storage, shared `APIClient` / `MeetingsAPI`, and synced upcoming +
/// recent meetings.
@MainActor
@Observable
final class WatchSessionManager: NSObject {
    private static let cachedContextKey = "collabute.watch.cachedContext.v1"

    private(set) var context: WatchAuthContext
    private(set) var isPhoneReachable = false
    private(set) var upcomingEvents: [WatchUpcomingEvent] = []
    private(set) var recentMeetings: [MeetingListItem] = []
    private(set) var isLoadingMeetings = false
    private(set) var lastSyncError: String?

    let tokenStore = WatchKeychainTokenStore()
    private(set) var apiClient: APIClient!
    private(set) var meetingsAPI: MeetingsAPI!
    private var refreshInFlight: Task<String?, Never>?

    var isSignedIn: Bool { context.isSignedIn }
    var userName: String? { context.userName }
    var organizationName: String? { context.organizationName }
    var recordingOptions: WatchRecordingOptions { context.recordingOptions }
    var activePhoneRecording: WatchActivePhoneRecording? { context.activePhoneRecording }

    override init() {
        let initial = Self.loadCachedContext() ?? .signedOut()
        self.context = initial
        self.upcomingEvents = initial.upcomingEvents
        super.init()

        if initial.isSignedIn, let userId = initial.userId {
            VoiceConsent.shared.signedIn(accountId: userId)
            if initial.voiceConsentGranted {
                VoiceConsent.shared.grant()
            }
            let owner = initial.organizationId ?? userId
            MeetingLocalData.setOwner("\(userId)|\(owner)")
        }

        let tokenProvider: TokenProvider = { [weak self] in
            await self?.validAccessToken()
        }
        let unauthorizedHandler: UnauthorizedHandler = { [weak self] _ in
            await self?.handleUnauthorized() ?? .rejected
        }
        let client = APIClient(tokenProvider: tokenProvider, unauthorizedHandler: unauthorizedHandler)
        self.apiClient = client
        self.meetingsAPI = MeetingsAPI(client: client)

        activateSession()
    }

    private func activateSession() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    // MARK: - Tokens

    /// Returns a fresh access token from Watch Keychain, asking the paired
    /// iPhone to refresh it when near expiry or missing.
    func validAccessToken() async -> String? {
        guard context.isSignedIn else { return nil }
        if let stored = tokenStore.read(), !stored.isExpired(buffer: 60) {
            return stored.accessToken
        }
        if let refreshed = await requestFreshTokenFromPhone() {
            return refreshed
        }
        // Fallback to the stored token if iPhone is temporarily out of reach;
        // the server will decide whether it's still valid.
        return tokenStore.read()?.accessToken
    }

    private func handleUnauthorized() async -> TokenRefreshOutcome {
        guard let refreshed = await requestFreshTokenFromPhone() else {
            return .unavailable
        }
        return .refreshed(refreshed)
    }

    private func requestFreshTokenFromPhone() async -> String? {
        if let existing = refreshInFlight {
            return await existing.value
        }
        let task = Task<String?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            guard let reply = await self.sendCommand(.refreshToken),
                  let tokenReply = WatchWire.decode(WatchTokenReply.self, from: reply, expectedKind: .tokenReply) else {
                return nil
            }
            if !tokenReply.isSignedIn {
                self.applyContext(.signedOut())
                return nil
            }
            if let token = tokenReply.accessToken, !token.isEmpty {
                self.tokenStore.save(.init(accessToken: token, expiresAt: tokenReply.expiresAt))
                return token
            }
            return nil
        }
        refreshInFlight = task
        let result = await task.value
        refreshInFlight = nil
        return result
    }

    // MARK: - Watch → iPhone messaging

    /// Sends a finished Flow dictation to the paired iPhone so iPhone copies
    /// it to UIPasteboard (and Apple Universal Clipboard). Returns `true` if
    /// iPhone confirmed immediate clipboard write, `false` if queued.
    func deliverFlowToClipboard(_ delivery: WatchFlowDelivery) async -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        guard session.activationState == .activated,
              let wire = try? WatchWire.encode(delivery, kind: .flowDelivery) else {
            return false
        }

        if session.isReachable {
            if let reply = await sendMessageAsync(wire),
               let ack = WatchWire.decode(WatchClipboardResult.self, from: reply, expectedKind: .clipboardResult) {
                return ack.copiedImmediately
            }
        }
        // Guaranteed background delivery when iPhone is locked/unreachable or
        // the immediate message timed out. Deduplicated by delivery.id on iPhone.
        session.transferUserInfo(wire)
        return false
    }

    func notifyMeetingEvent(_ event: WatchMeetingEvent) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              let wire = try? WatchWire.encode(event, kind: .meetingEvent) else { return }
        if session.isReachable {
            session.sendMessage(wire, replyHandler: nil) { error in
                watchSessionLog.debug("meeting event sendMessage failed, falling back: \(error.localizedDescription, privacy: .public)")
                session.transferUserInfo(wire)
            }
        } else {
            session.transferUserInfo(wire)
        }
    }

    func requestContextRefresh() async {
        guard let reply = await sendCommand(.requestContext),
              let incoming = WatchWire.decode(WatchAuthContext.self, from: reply, expectedKind: .authContext) else {
            return
        }
        applyContext(incoming)
    }

    func sendPhoneRecordingCommand(_ command: WatchRemoteCommand) {
        Task { _ = await sendCommand(command) }
    }

    private func sendCommand(_ command: WatchRemoteCommand) async -> [String: Any]? {
        guard WCSession.isSupported() else { return nil }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable,
              let wire = try? WatchWire.encode(command, kind: .remoteCommand) else {
            return nil
        }
        return await sendMessageAsync(wire)
    }

    private func sendMessageAsync(_ wire: [String: Any]) async -> [String: Any]? {
        let box = SendableDict(wire)
        return await withCheckedContinuation { continuation in
            WCSession.default.sendMessage(
                box.value,
                replyHandler: { reply in
                    continuation.resume(returning: SendableDict(reply).value)
                },
                errorHandler: { error in
                    watchSessionLog.debug("sendMessage error: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: nil)
                }
            )
        }
    }

    // MARK: - Meetings data

    func refreshMeetings() async {
        guard context.isSignedIn else {
            recentMeetings = []
            return
        }
        isLoadingMeetings = true
        defer { isLoadingMeetings = false }

        async let fetchedMeetings = try? meetingsAPI.list(page: 1, limit: 15)
        async let fetchedEvents = try? meetingsAPI.upcomingEvents(hoursAhead: 24)

        if let meetings = await fetchedMeetings {
            recentMeetings = meetings
            lastSyncError = nil
        }
        if let events = await fetchedEvents {
            let now = Date.now
            upcomingEvents = events
                .filter { $0.endTime > now }
                .sorted { $0.startTime < $1.startTime }
                .prefix(8)
                .map { event in
                    WatchUpcomingEvent(
                        id: event.id,
                        title: event.title.isEmpty ? "Untitled meeting" : event.title,
                        startTime: event.startTime,
                        endTime: event.endTime,
                        meetingUrl: event.meetingUrl,
                        attendeeCount: event.attendees.count
                    )
                }
        }
    }

    // MARK: - Context intake

    func applyContext(_ incoming: WatchAuthContext) {
        let previousUserId = context.userId
        context = incoming.redactingToken

        if incoming.isSignedIn {
            if let token = incoming.accessToken, !token.isEmpty {
                tokenStore.save(.init(accessToken: token, expiresAt: incoming.accessTokenExpiresAt))
            }
            if let userId = incoming.userId {
                VoiceConsent.shared.signedIn(accountId: userId)
                if incoming.voiceConsentGranted {
                    VoiceConsent.shared.grant()
                }
                let owner = incoming.organizationId ?? userId
                MeetingLocalData.setOwner("\(userId)|\(owner)")
            }
            if !incoming.upcomingEvents.isEmpty || upcomingEvents.isEmpty {
                upcomingEvents = incoming.upcomingEvents
            }
            Self.saveCachedContext(incoming.redactingToken)
            if previousUserId != incoming.userId {
                Task { await refreshMeetings() }
            }
        } else {
            tokenStore.clear()
            VoiceConsent.shared.signedOut()
            MeetingLocalData.setOwner(nil)
            upcomingEvents = []
            recentMeetings = []
            Self.saveCachedContext(.signedOut())
        }
    }

    private static func loadCachedContext() -> WatchAuthContext? {
        guard let data = UserDefaults.standard.data(forKey: cachedContextKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchAuthContext.self, from: data)
    }

    private static func saveCachedContext(_ context: WatchAuthContext) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(context.redactingToken) {
            UserDefaults.standard.set(data, forKey: cachedContextKey)
        }
    }
}

private final class SendableDict: @unchecked Sendable {
    let value: [String: Any]
    init(_ value: [String: Any]) { self.value = value }
}

extension WatchSessionManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        if let error {
            watchSessionLog.warning("Watch WCSession activation failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard activationState == .activated else { return }
        let existing = SendableDict(session.receivedApplicationContext)
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPhoneReachable = reachable
            if let incoming = WatchWire.decode(WatchAuthContext.self, from: existing.value, expectedKind: .authContext) {
                self.applyContext(incoming)
            }
            if reachable {
                await self.requestContextRefresh()
            }
            if self.isSignedIn {
                await self.refreshMeetings()
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            self?.isPhoneReachable = reachable
            if reachable {
                await self?.requestContextRefresh()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let box = SendableDict(applicationContext)
        Task { @MainActor [weak self] in
            if let incoming = WatchWire.decode(WatchAuthContext.self, from: box.value, expectedKind: .authContext) {
                self?.applyContext(incoming)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let box = SendableDict(userInfo)
        Task { @MainActor [weak self] in
            if let incoming = WatchWire.decode(WatchAuthContext.self, from: box.value, expectedKind: .authContext) {
                self?.applyContext(incoming)
            }
        }
    }
}
