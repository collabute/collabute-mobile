import SwiftUI
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Tasks
import Profile
import Realtime

@main
struct CollabuteApp: App {
    @UIApplicationDelegateAdaptor(CollabuteAppDelegate.self) private var appDelegate

    @State private var auth: AuthService
    @State private var meetingsStore: MeetingsStore
    @State private var tasksStore: TasksStore
    @State private var chatHomeSession: ChatSession
    @State private var notificationCenter: CBNotificationCenter
    @State private var realtime: RealtimeEventsClient
    @State private var pushService: PushService
    @State private var teamAPI: TeamAPI
    @State private var prefs: SettingsPrefs
    @State private var pendingDeepLink: TapTarget?
    @State private var activeCacheOwner: String?
    @State private var signOutTask: Task<Void, Never>?
    private let chatClient: ChatClient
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
        let apiClient = APIClient { [weak auth] in
            await MainActor.run { auth?.currentAccessToken() }
        }
        let meetingsAPI = MeetingsAPI(client: apiClient)
        let tasksAPI = TasksAPI(client: apiClient)
        let chatClient = ChatClient { [weak auth] in
            await MainActor.run { auth?.currentAccessToken() }
        }
        let meetingsStore = MeetingsStore(api: meetingsAPI)
        let tasksStore = TasksStore(api: tasksAPI)
        let notificationCenter = CBNotificationCenter()
        let realtime = RealtimeEventsClient(tokenProvider: { [weak auth] in
            await MainActor.run { auth?.currentAccessToken() }
        })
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
                    summary: prefs.notifSummary,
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
        // RecordingSession snapshots prefs at start-time; the closure here
        // reads the latest values at each new recording.
        self.makeRecordingSession = { [weak auth, prefs] in
            RecordingSession(
                api: meetingsAPI,
                tokenProvider: { [weak auth] in
                    await MainActor.run { auth?.currentAccessToken() }
                },
                optionsProvider: { [prefs] in
                    RecordingOptions(
                        autoTranscribe: prefs.autoTranscribe,
                        diarize: prefs.diarize,
                        hiFi: prefs.hiFi,
                        autoSummary: prefs.autoSummary,
                        extractActions: prefs.extractActions,
                        pushTasks: prefs.pushTasks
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

        // Bridge delegate → service so APNs callbacks flow through.
        CollabuteAppDelegate.pushService = pushService
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                auth: auth,
                meetingsStore: meetingsStore,
                tasksStore: tasksStore,
                chatHomeSession: chatHomeSession,
                chatClient: chatClient,
                teamAPI: teamAPI,
                notificationCenter: notificationCenter,
                prefs: prefs,
                makeRecordingSession: makeRecordingSession,
                onSignOut: performSignOut
            )
                .preferredColorScheme(prefs.preferredColorScheme)
                .tint(prefs.accentColor)
                // NOTE: `colorSchemeContrast` is read-only in SwiftUI — it
                // reflects the iOS Accessibility setting. The `prefs.increaseContrast`
                // toggle persists the user's preference, but applying
                // contrast-sensitive rendering is a follow-up in DesignSystem
                // (heavier borders, higher-opacity muted text).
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
                    guard AuthService.isAuthCallbackURL(url) else { return }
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
                }
                .onChange(of: auth.state) { _, newState in handleAuthChange(newState) }
                .onChange(of: scenePhase) { _, newPhase in handleScenePhase(newPhase) }
                .task {
                    await auth.restore()
                    handleAuthChange(auth.state)
                    notificationCenter.onNavigate = { [weak meetingsStore, weak tasksStore] target in
                        DispatchQueue.main.async {
                            switch target {
                            case .meeting(let id):
                                meetingsStore?.openMeetingFromDeepLink(id: id)
                            case .task(let id):
                                tasksStore?.pendingDeepLinkTaskId = id
                            case .inbox, .url:
                                break
                            }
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
            #if DEBUG
            // The fake preview session has no tokens: skip sockets and the push prompt.
            if ProcessInfo.processInfo.environment["CB_DEV_FAKE_SESSION"] == "1" { return }
            #endif
            Task {
                await realtime.connect()
                await pushService.requestAndRegister()
            }
        case .signedOut:
            activeCacheOwner = nil
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            Task {
                realtime.disconnect()
                notificationCenter.clearAll()
            }
        case .sessionExpired:
            activeCacheOwner = nil
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            Task {
                realtime.disconnect()
                notificationCenter.clearAll()
            }
        case .signingIn:
            break
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        guard case .signedIn = auth.state else { return }
        if phase == .active {
            Task { await realtime.connect() }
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
            activeCacheOwner = nil
            auth.signOut()
        }
        signOutTask = task
        await task.value
        signOutTask = nil
    }

    private func updateCacheOwner(_ user: AuthUser) {
        let owner = user.organizationId ?? user.id
        if let activeCacheOwner, activeCacheOwner != owner {
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
        }
        activeCacheOwner = owner
        meetingsStore.setCacheOwner(owner)
        tasksStore.setCacheOwner(owner)
        tasksStore.currentUserId = user.id
    }

    private func clearFeatureSnapshots() {
        LocalSnapshotCache.clear(keys: [MeetingsStore.cacheKey, TasksStore.cacheKey])
    }
}
