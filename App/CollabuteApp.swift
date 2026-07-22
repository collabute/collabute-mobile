import SwiftUI
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Tasks
import Profile
import Realtime
import Inbox
import Audio

@main
struct CollabuteApp: App {
    @UIApplicationDelegateAdaptor(CollabuteAppDelegate.self) private var appDelegate

    @State private var auth: AuthService
    @State private var meetingsStore: MeetingsStore
    @State private var tasksStore: TasksStore
    @State private var inboxStore: InboxStore
    @State private var chatHomeSession: ChatSession
    @State private var notificationCenter: CBNotificationCenter
    @State private var realtime: RealtimeEventsClient
    @State private var pushService: PushService
    @State private var teamAPI: TeamAPI
    @State private var prefs: SettingsPrefs
    @State private var pendingDeepLink: TapTarget?
    @State private var activeCacheOwner: String?
    @State private var recoveredAudioOwner: String?
    @State private var signOutTask: Task<Void, Never>?
    private let chatClient: ChatClient
    private let meetingsAPI: MeetingsAPI
    private let audioUploadStore: DurableAudioUploadStore
    private let makeRecordingSession: () -> RecordingSession

    @Environment(\.scenePhase) private var scenePhase

    init() {
        let prefs = SettingsPrefs()
        // Honor the persisted theme at UIKit level so any UIKit-backed views
        // (ASWebAuthenticationSession, UNNotificationCenter sheets, etc.)
        // pick up the right interface style on launch. SwiftUI-side theming
        // happens via .preferredColorScheme in `body` below.
        UIView.appearance().overrideUserInterfaceStyle = {
            switch prefs.theme {
            case .system: return .unspecified
            case .light:  return .light
            case .dark:   return .dark
            }
        }()

        let auth = AuthService()
        // Capture a weak ref to avoid a retain cycle: the APIClient lives for the
        // app's lifetime, and its tokenProvider closure would otherwise strongly
        // hold onto AuthService forever.
        let apiClient = APIClient(
            unauthorizedTokenProvider: { [weak auth] rejectedToken in
                await auth?.refreshAccessToken(afterUnauthorizedToken: rejectedToken)
            },
            tokenProvider: { [weak auth] in
                await auth?.validAccessToken()
            }
        )
        let meetingsAPI = MeetingsAPI(client: apiClient)
        let audioUploadStore = DurableAudioUploadStore(client: apiClient)
        let tasksAPI = TasksAPI(client: apiClient)
        let chatClient = ChatClient(
            unauthorizedTokenProvider: { [weak auth] rejectedToken in
                await auth?.refreshAccessToken(afterUnauthorizedToken: rejectedToken)
            },
            tokenProvider: { [weak auth] in
                await auth?.validAccessToken()
            }
        )
        let meetingsStore = MeetingsStore(api: meetingsAPI)
        let tasksStore = TasksStore(api: tasksAPI)
        let inboxStore = InboxStore(repository: InboxAPI(client: apiClient))
        let notificationCenter = CBNotificationCenter()
        let realtime = RealtimeEventsClient(
            unauthorizedTokenProvider: { [weak auth] rejectedToken in
                await auth?.refreshAccessToken(afterUnauthorizedToken: rejectedToken)
            },
            tokenProvider: { [weak auth] in
                await auth?.validAccessToken()
            }
        )
        // PushService queries the prefs provider on every push, so toggling
        // a notification switch in Settings affects the next delivery without
        // any restart. `[prefs]` captures the class instance by reference.
        let pushService = PushService(
            apiClient: apiClient,
            center: notificationCenter,
            prefsProvider: { [prefs] in
                NotificationPrefs(
                    upcoming: prefs.notifUpcoming,
                    autojoin: prefs.notifAutojoin,
                    // The canonical MEETING_SUMMARY delivery mode now lives
                    // on the server. Device push filtering must not override
                    // an approved server delivery with a stale local toggle.
                    summary: true,
                    mention: prefs.notifMention,
                    assigned: prefs.notifAssigned,
                    due: prefs.notifDue,
                    quietEnabled: prefs.quietEnabled,
                    quietStartMinutes: prefs.quietStartMinutes,
                    quietEndMinutes: prefs.quietEndMinutes
                )
            }
        )
        let teamAPI = TeamAPI(client: apiClient)

        _auth = State(initialValue: auth)
        _meetingsStore = State(initialValue: meetingsStore)
        _tasksStore = State(initialValue: tasksStore)
        _inboxStore = State(initialValue: inboxStore)
        _chatHomeSession = State(initialValue: ChatSession(
            client: chatClient,
            endpoint: .general,
            suggestions: ChatSession.homeSuggestions,
            emptyStateHeadline: "Ask across every meeting, transcript and task."
        ))
        _notificationCenter = State(initialValue: notificationCenter)
        _realtime = State(initialValue: realtime)
        _pushService = State(initialValue: pushService)
        _teamAPI = State(initialValue: teamAPI)
        _prefs = State(initialValue: prefs)
        self.chatClient = chatClient
        self.meetingsAPI = meetingsAPI
        self.audioUploadStore = audioUploadStore
        // RecordingSession snapshots prefs at start-time; the closure here
        // reads the latest values at each new recording.
        self.makeRecordingSession = { [weak auth, prefs] in
            RecordingSession(
                api: meetingsAPI,
                tokenProvider: { [weak auth] in
                    await auth?.validAccessToken()
                },
                unauthorizedTokenProvider: { [weak auth] rejectedToken in
                    await auth?.refreshAccessToken(afterUnauthorizedToken: rejectedToken)
                },
                audioUploadStore: audioUploadStore,
                storageOwnerID: {
                    guard let auth else { return nil }
                    switch auth.state {
                    case .signedIn(let user), .sessionExpired(let user):
                        return Self.audioStorageOwner(for: user)
                    case .signedOut, .signingIn:
                        return nil
                    }
                }(),
                optionsProvider: { [prefs] in
                    RecordingOptions(
                        // Mandatory until the backend exposes selectable
                        // processing and offline capture has a durable upload
                        // path. Legacy false values must not create an empty
                        // meeting.
                        autoTranscribe: true,
                        diarize: true,
                        hiFi: prefs.hiFi,
                        autoSummary: true,
                        extractActions: true,
                        pushTasks: true
                    )
                }
            )
        }

        // Fan-out hooks: realtime events update feature stores in place.
        notificationCenter.onMeetingStatusChange = { [weak meetingsStore] change in
            meetingsStore?.applyStatusChange(change)
            Task { await meetingsStore?.refresh() }
        }
        notificationCenter.onMeetingOverviewCompleted = { [weak meetingsStore] overview in
            meetingsStore?.applyOverviewCompleted(overview)
            Task { await meetingsStore?.refresh() }
        }
        notificationCenter.onTaskUpdated = { [weak tasksStore] _ in
            Task { await tasksStore?.refresh() }
        }
        notificationCenter.onTaskExtracted = { [weak tasksStore] _ in
            Task { await tasksStore?.refresh() }
        }
        notificationCenter.onInboxChanged = { [weak inboxStore] in
            Task { await inboxStore?.refresh() }
        }

        // Bridge delegate → service so APNs callbacks flow through.
        CollabuteAppDelegate.pushService = pushService
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                auth: auth,
                meetingsStore: meetingsStore,
                tasksStore: tasksStore,
                inboxStore: inboxStore,
                chatHomeSession: chatHomeSession,
                chatClient: chatClient,
                teamAPI: teamAPI,
                notificationCenter: notificationCenter,
                prefs: prefs,
                pendingDeepLink: $pendingDeepLink,
                makeRecordingSession: makeRecordingSession,
                onSignOut: performSignOut
            )
                .preferredColorScheme(prefs.preferredColorScheme)
                .tint(prefs.accentColor)
                .environment(\.cbIncreaseContrast, prefs.increaseContrast)
                .dynamicTypeSize(prefs.dynamicType ? .xSmall ... .accessibility3 : .large ... .large)
                .onOpenURL { url in
                    #if DEBUG
                    if url.host == "dev", url.pathComponents.dropFirst().first == "meeting",
                       let id = url.pathComponents.last,
                       !id.isEmpty,
                       id.rangeOfCharacter(from: .alphanumerics.inverted) == nil {
                        meetingsStore.openMeetingFromDeepLink(id: id)
                        return
                    }
                    #endif
                    if AuthService.isAuthCallbackURL(url) {
                        guard auth.isAwaitingCallback else { return }
                        Task { @MainActor in
                            let wasAwaitingCallback = auth.isAwaitingCallback
                            do {
                                try await auth.handleCallback(url: url)
                            } catch {
                                // Surface so the login screen can render the error —
                                // but only while an interactive sign-in is active.
                                if wasAwaitingCallback {
                                    auth.markCallbackError(error)
                                }
                            }
                        }
                        return
                    }
                    guard ["collabute-mobile", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
                    pendingDeepLink = .url(url)
                }
                .onChange(of: auth.state) { _, newState in handleAuthChange(newState) }
                .onChange(of: scenePhase) { _, newPhase in handleScenePhase(newPhase) }
                .task {
                    await auth.restore()
                    handleAuthChange(auth.state)
                    notificationCenter.onNavigate = { target in
                        DispatchQueue.main.async {
                            pendingDeepLink = target
                        }
                    }
                    let stream = realtime.events()
                    for await event in stream {
                        notificationCenter.ingest(event)
                    }
                }
        }
    }

    // MARK: - Lifecycle

    private func handleAuthChange(_ newState: AuthState) {
        switch newState {
        case .signedIn(let user):
            updateCacheOwner(user)
            Task {
                await recoverPendingAudio(for: Self.audioStorageOwner(for: user))
                await inboxStore.load()
                await realtime.connect()
                await pushService.requestAndRegister()
            }
        case .signedOut:
            activeCacheOwner = nil
            recoveredAudioOwner = nil
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            meetingsStore.setCacheOwner(nil)
            tasksStore.setCacheOwner(nil)
            chatHomeSession.resetForAccountTransition()
            inboxStore.reset()
            Task {
                realtime.disconnect()
                notificationCenter.clearAll()
            }
        case .sessionExpired:
            // Keep the current account's visible data while the blocking
            // re-auth sheet is shown. RootView prevents new interactions and
            // API requests cannot obtain a valid bearer until re-auth succeeds.
            Task {
                realtime.disconnect()
            }
        case .signingIn:
            break
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        guard case .signedIn = auth.state else { return }
        if phase == .active {
            Task {
                if case .signedIn(let user) = auth.state {
                    await recoverPendingAudio(for: Self.audioStorageOwner(for: user))
                }
                await inboxStore.refreshUnreadCount()
                await realtime.connect()
            }
        }
    }

    private func performSignOut() async {
        guard signOutTask == nil else { return }
        let task = Task { @MainActor in
            do {
                try await pushService.unregister()
            } catch {
                // Keep the APNs token persisted for a later retry; logout must
                // still clear local credentials on user request.
            }
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            meetingsStore.setCacheOwner(nil)
            tasksStore.setCacheOwner(nil)
            chatHomeSession.resetForAccountTransition()
            inboxStore.reset()
            activeCacheOwner = nil
            auth.signOut()
        }
        signOutTask = task
        await task.value
        signOutTask = nil
    }

    private func updateCacheOwner(_ user: AuthUser) {
        let owner = user.accountScopedCacheOwner
        if let activeCacheOwner, activeCacheOwner != owner {
            recoveredAudioOwner = nil
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            inboxStore.reset()
            chatHomeSession.resetForAccountTransition()
        }
        activeCacheOwner = owner
        meetingsStore.setCacheOwner(owner)
        tasksStore.setCacheOwner(owner)
        tasksStore.currentUserId = user.id
    }

    private func recoverPendingAudio(for ownerID: String) async {
        guard recoveredAudioOwner != ownerID else { return }
        let sessions = await audioUploadStore.recoverySessions(ownerID: ownerID)
        guard !sessions.isEmpty else {
            recoveredAudioOwner = ownerID
            return
        }

        var allRecovered = true
        for session in sessions {
            do {
                if session.state == .discarding {
                    try await audioUploadStore.deleteRemoteAudio(
                        ownerID: ownerID,
                        meetingID: session.meetingID
                    )
                    try await meetingsAPI.deleteIfPresent(id: session.meetingID)
                    try await audioUploadStore.clearSession(
                        ownerID: ownerID,
                        meetingID: session.meetingID
                    )
                    continue
                }

                await audioUploadStore.resumePendingUploads(ownerID: ownerID)
                let status = await audioUploadStore.flush(
                    ownerID: ownerID,
                    meetingID: session.meetingID
                )
                guard status.pendingChunks == 0 else {
                    allRecovered = false
                    continue
                }
                if session.state != .finalized {
                    _ = try await meetingsAPI.endMeeting(id: session.meetingID)
                }
                try await audioUploadStore.markFinalized(
                    ownerID: ownerID,
                    meetingID: session.meetingID
                )
            } catch {
                allRecovered = false
            }
        }

        if allRecovered {
            recoveredAudioOwner = ownerID
            await meetingsStore.refresh()
        }
    }

    private func clearFeatureSnapshots() {
        LocalSnapshotCache.clear(keys: [MeetingsStore.cacheKey, TasksStore.cacheKey])
    }

    private static func audioStorageOwner(for user: AuthUser) -> String {
        user.accountScopedCacheOwner
    }
}
