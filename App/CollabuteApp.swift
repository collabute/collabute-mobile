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
        // AI options closure used by both the home session and scoped
        // meeting/task sessions. Reads the latest SettingsPrefs on every send.
        let aiOptionsProvider: @MainActor () -> ChatAIOptions = { [prefs] in
            ChatAIOptions(
                model: prefs.aiModel.apiId,
                tone: prefs.aiTone.apiId,
                memoryEnabled: prefs.memEnabled,
                shareWithTeam: prefs.aiShare
            )
        }
        _chatHomeSession = State(initialValue: ChatSession(
            client: chatClient,
            endpoint: .general,
            suggestions: ChatSession.homeSuggestions,
            emptyStateHeadline: "Ask across every meeting, transcript and task.",
            aiOptionsProvider: aiOptionsProvider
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
        notificationCenter.onMeetingStatusChange = { [weak meetingsStore] _ in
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
                makeRecordingSession: makeRecordingSession
            )
                .preferredColorScheme(prefs.preferredColorScheme)
                .tint(prefs.accentColor)
                // NOTE: `colorSchemeContrast` is read-only in SwiftUI — it
                // reflects the iOS Accessibility setting. The `prefs.increaseContrast`
                // toggle persists the user's preference, but applying
                // contrast-sensitive rendering is a follow-up in DesignSystem
                // (heavier borders, higher-opacity muted text).
                .dynamicTypeSize(prefs.dynamicType ? .xSmall ... .accessibility3 : .large ... .large)
                .overlay(alignment: .top) {
                    ToastHost(center: notificationCenter)
                        .allowsHitTesting(!notificationCenter.toasts.isEmpty)
                }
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
                    Task { @MainActor in
                        do {
                            try await auth.handleCallback(url: url)
                        } catch {
                            // Surface so the login screen can render the error —
                            // silently swallowing hides crafted/stale callbacks.
                            auth.markCallbackError(error)
                        }
                    }
                }
                .onChange(of: auth.state) { _, newState in handleAuthChange(newState) }
                .onChange(of: scenePhase) { _, newPhase in handleScenePhase(newPhase) }
                .task {
                    await auth.restore()
                    if case .signedIn = auth.state {
                        await realtime.connect()
                        await pushService.requestAndRegister()
                    }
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
        case .signedIn:
            Task {
                await realtime.connect()
                await pushService.requestAndRegister()
            }
        case .signedOut, .sessionExpired:
            Task {
                await pushService.unregister()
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
}
