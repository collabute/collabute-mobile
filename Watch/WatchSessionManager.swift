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
final class WatchSessionManager {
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
    @ObservationIgnored private var refreshInFlight: Task<String?, Never>?
    @ObservationIgnored private var wcDelegate: WatchSessionDelegateProxy?

    var isSignedIn: Bool { context.isSignedIn }
    var userName: String? { context.userName }
    var organizationName: String? { context.organizationName }
    var recordingOptions: WatchRecordingOptions { context.recordingOptions }
    var activePhoneRecording: WatchActivePhoneRecording? { context.activePhoneRecording }

    init() {
        let initial = Self.loadCachedContext() ?? .signedOut()
        self.context = initial
        self.upcomingEvents = initial.upcomingEvents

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
        let proxy = WatchSessionDelegateProxy(owner: self)
        self.wcDelegate = proxy
        let session = WCSession.default
        session.delegate = proxy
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

    /// What happened to a Flow dictation sent to the paired iPhone.
    enum FlowDeliveryOutcome: Equatable, Sendable {
        /// iPhone wrote it to the clipboard (and Universal Clipboard).
        case copied
        /// iPhone has it, but iOS blocks clipboard writes from the background:
        /// `alert` says whether a "tap to copy" notification is showing.
        case waitingOnPhone(alert: Bool)
        /// iPhone wasn't reachable; WatchConnectivity delivers it later.
        case queued
    }

    /// Sends a finished Flow dictation to the paired iPhone so iPhone copies
    /// it to UIPasteboard (and Apple Universal Clipboard).
    func deliverFlowToClipboard(_ delivery: WatchFlowDelivery) async -> FlowDeliveryOutcome {
        guard WCSession.isSupported() else { return .queued }
        let session = WCSession.default
        guard session.activationState == .activated,
              let wire = try? WatchWire.encode(delivery, kind: .flowDelivery) else {
            return .queued
        }

        if session.isReachable {
            if let reply = await sendMessageAsync(wire),
               let ack = WatchWire.decode(WatchClipboardResult.self, from: reply, expectedKind: .clipboardResult) {
                return ack.copiedImmediately ? .copied : .waitingOnPhone(alert: ack.alertPosted ?? true)
            }
        }
        // Guaranteed background delivery when iPhone is locked/unreachable or
        // the immediate message timed out. Deduplicated by delivery.id on iPhone.
        session.transferUserInfo(wire)
        return .queued
    }

    func notifyMeetingEvent(_ event: WatchMeetingEvent) {
        guard WCSession.isSupported(),
              let wire = try? WatchWire.encode(event, kind: .meetingEvent) else { return }
        WatchSessionTransport.sendOrTransfer(SendableDict(wire))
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
        let reply = await WatchSessionTransport.sendMessage(SendableDict(wire), timeout: .seconds(8))
        return reply?.value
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
    fileprivate func handleActivation(reachable: Bool, existingContext: [String: Any]) async {
        isPhoneReachable = reachable
        if let incoming = WatchWire.decode(WatchAuthContext.self, from: existingContext, expectedKind: .authContext) {
            applyContext(incoming)
        }
        if reachable {
            await requestContextRefresh()
        }
        if isSignedIn {
            await refreshMeetings()
        }
    }

    fileprivate func handleReachabilityChange(_ reachable: Bool) async {
        isPhoneReachable = reachable
        if reachable {
            await requestContextRefresh()
        }
    }

    fileprivate func handleIncomingContextPayload(_ payload: [String: Any]) {
        if let incoming = WatchWire.decode(WatchAuthContext.self, from: payload, expectedKind: .authContext) {
            applyContext(incoming)
        }
    }
}

private final class SendableDict: @unchecked Sendable {
    let value: [String: Any]
    init(_ value: [String: Any]) { self.value = value }
}

/// Non-actor-isolated WatchConnectivity transport so ObjC `replyHandler` and
/// `errorHandler` closures invoked on WatchConnectivity's background queue
/// never inherit `@MainActor` isolation checks under Swift 6.
private enum WatchSessionTransport {
    static func sendMessage(_ request: SendableDict, timeout: Duration) async -> SendableDict? {
        await withCheckedContinuation { continuation in
            let state = OSAllocatedUnfairLock<CheckedContinuation<SendableDict?, Never>?>(
                initialState: continuation
            )
            let resumeOnce: @Sendable (SendableDict?) -> Void = { value in
                let pending = state.withLock { current -> CheckedContinuation<SendableDict?, Never>? in
                    let taken = current
                    current = nil
                    return taken
                }
                pending?.resume(returning: value)
            }

            Task.detached {
                try? await Task.sleep(for: timeout)
                resumeOnce(nil)
            }

            WCSession.default.sendMessage(
                request.value,
                replyHandler: { reply in
                    resumeOnce(SendableDict(reply))
                },
                errorHandler: { error in
                    watchSessionLog.debug("sendMessage error: \(error.localizedDescription, privacy: .public)")
                    resumeOnce(nil)
                }
            )
        }
    }

    static func sendOrTransfer(_ box: SendableDict) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(box.value, replyHandler: nil) { error in
                watchSessionLog.debug("meeting event sendMessage failed, falling back: \(error.localizedDescription, privacy: .public)")
                WCSession.default.transferUserInfo(box.value)
            }
        } else {
            session.transferUserInfo(box.value)
        }
    }
}

/// Keeps `NSObject` / `WCSessionDelegate` conformance separate from the
/// `@MainActor @Observable` view model.
private final class WatchSessionDelegateProxy: NSObject, WCSessionDelegate, @unchecked Sendable {
    private weak var owner: WatchSessionManager?

    init(owner: WatchSessionManager) {
        self.owner = owner
        super.init()
    }

    func session(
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
        Task { @MainActor [weak owner] in
            await owner?.handleActivation(reachable: reachable, existingContext: existing.value)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak owner] in
            await owner?.handleReachabilityChange(reachable)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let box = SendableDict(applicationContext)
        Task { @MainActor [weak owner] in
            owner?.handleIncomingContextPayload(box.value)
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let box = SendableDict(userInfo)
        Task { @MainActor [weak owner] in
            owner?.handleIncomingContextPayload(box.value)
        }
    }
}
