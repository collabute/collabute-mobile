import Flow
import Obvee
import Routines
import SwiftUI
import UIKit
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Profile
import Realtime

@main
struct CollabuteApp: App {
    @UIApplicationDelegateAdaptor(CollabuteAppDelegate.self) private var appDelegate

    @State private var auth: AuthService
    @State private var meetingsStore: MeetingsStore
    @State private var chatHome: ChatConversation
    @State private var notificationCenter: CBNotificationCenter
    @State private var realtime: RealtimeEventsClient
    @State private var pushService: PushService
    @State private var teamAPI: TeamAPI
    @State private var prefs: SettingsPrefs
    @State private var pendingDeepLink: TapTarget?
    @State private var activeCacheOwner: String?
    @State private var signOutTask: Task<Void, Never>?
    @State private var flow: FlowController
    @State private var upcoming: UpcomingStore
    @State private var inbox: InboxStore
    @State private var routines: RoutinesStore
    @State private var jobs: JobsStore
    @State private var obvee: ObveeSession
    private let chatClient: ChatClient
    private let chatAPI: ChatAPI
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
        let chatClient = ChatClient { [weak auth] in
            await MainActor.run { auth?.currentAccessToken() }
        }
        let meetingsStore = MeetingsStore(api: meetingsAPI)
        let upcoming = UpcomingStore(api: meetingsAPI)
        UpcomingStore.registerNotificationCategory()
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
        let flow = FlowController(api: FlowAPI(client: apiClient))
        FlowDiagnostics.note("app launched, state \(UIApplication.shared.applicationState.rawValue)")
        // A Flow island left open by a run iOS suspended.
        FlowController.endStaleActivities(except: nil)
        // The Action Button, Control Center and Siri reach Flow through these.
        // Launched in the background, the app hasn't restored its session yet.
        // The login is restored while the microphone starts, not before it:
        // iOS only lets a background app start recording right away.
        flow.beforeConnect = { [weak auth] in
            guard let auth else { return }
            if case .signedOut = auth.state { await auth.restore() }
            await auth.ensureFreshToken()
        }
        FlowIntentBridge.toggle = { [flow] in
            FlowDiagnostics.note("intent: toggle, phase \(flow.phase)")
            await flow.toggle(autoStop: true)
            return flow.blockedInBackground
        }
        FlowIntentBridge.stop = { [flow] in await flow.stop() }
        FlowIntentBridge.copy = { [flow] in flow.copyPending() }
        FlowIntentBridge.dictate = { [flow] in
            FlowDiagnostics.note("intent: dictate, phase \(flow.phase)")
            if flow.phase.isActive {
                // The second run stops the first; both return the text.
                await flow.stop()
                if case .copied(let text) = flow.phase { return (false, text) }
                return (false, await flow.waitUntilDone())
            }
            flow.copyHandledByShortcut = true
            await flow.start(autoStop: true)
            if flow.blockedInBackground { return (true, nil) }
            return (false, await flow.waitUntilDone())
        }
        #if DEBUG
        // CB_DEV_PASTE_TEST=1: write the clipboard from the background and log
        // whether iOS took it.
        if ProcessInfo.processInfo.environment["CB_DEV_PASTE_TEST"] == "1" {
            Task { @MainActor in
                let task = UIApplication.shared.beginBackgroundTask()
                try? await Task.sleep(for: .seconds(6))
                let before = UIPasteboard.general.changeCount
                let marker = "paste test \(Int(Date.now.timeIntervalSince1970))"
                UIPasteboard.general.string = marker
                UserDefaults.standard.set(marker, forKey: "dev.pasteMarker")
                let after = UIPasteboard.general.changeCount
                FlowDiagnostics.note("paste test: wrote in state \(UIApplication.shared.applicationState.rawValue), changeCount \(before) -> \(after)")
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        if ProcessInfo.processInfo.environment["CB_DEV_PASTE_CHECK"] == "1",
           let marker = UserDefaults.standard.string(forKey: "dev.pasteMarker") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                let now = UIPasteboard.general.string ?? "<nil>"
                FlowDiagnostics.note("paste check in state \(UIApplication.shared.applicationState.rawValue): \(now == marker ? "MATCH" : "no match (\(now.prefix(40)))"), changeCount \(UIPasteboard.general.changeCount)")
            }
        }
        // CB_DEV_FLOW_BACKGROUND=N: on a background launch, record N seconds
        // through the intent's path, to test what the Action Button does.
        if let raw = ProcessInfo.processInfo.environment["CB_DEV_FLOW_BACKGROUND"], let seconds = Double(raw) {
            Task { @MainActor in
                // Time to send the app to the background; keep running there.
                let task = UIApplication.shared.beginBackgroundTask()
                try? await Task.sleep(for: .seconds(6))
                _ = await FlowIntentBridge.toggle?()
                defer { UIApplication.shared.endBackgroundTask(task) }
                try? await Task.sleep(for: .seconds(seconds))
                _ = await FlowIntentBridge.toggle?()
            }
        }
        #endif

        _auth = State(initialValue: auth)
        _meetingsStore = State(initialValue: meetingsStore)
        _chatHome = State(initialValue: ChatConversation(scope: .home, client: chatClient, api: ChatAPI(client: apiClient)))
        self.chatAPI = ChatAPI(client: apiClient)
        _notificationCenter = State(initialValue: notificationCenter)
        _realtime = State(initialValue: realtime)
        _pushService = State(initialValue: pushService)
        _teamAPI = State(initialValue: teamAPI)
        _prefs = State(initialValue: prefs)
        _flow = State(initialValue: flow)
        _upcoming = State(initialValue: upcoming)
        let inbox = InboxStore(client: apiClient)
        _inbox = State(initialValue: inbox)
        _routines = State(initialValue: RoutinesStore(client: apiClient))
        _jobs = State(initialValue: JobsStore(client: apiClient))
        let obvee = ObveeSession(api: ObveeAPI(client: apiClient) { [weak auth] in
            await MainActor.run { auth?.currentAccessToken() }
        })
        _obvee = State(initialValue: obvee)
        // The Action Button, Control Center and Siri reach Obvee through these.
        obvee.beforeConnect = { [weak auth] in
            guard let auth else { return }
            if case .signedOut = auth.state { await auth.restore() }
            await auth.ensureFreshToken()
        }
        ObveeIntentBridge.toggle = { [obvee] in
            await obvee.toggle()
            return obvee.blockedInBackground
        }
        ObveeIntentBridge.stop = { [obvee] in obvee.stop(reason: nil) }
        notificationCenter.onInboxNotification = { [weak inbox] item in inbox?.insert(item) }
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

        // Bridge delegate → service so APNs callbacks flow through.
        CollabuteAppDelegate.pushService = pushService
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                auth: auth,
                meetingsStore: meetingsStore,
                chatHome: chatHome,
                chatClient: chatClient,
                chatAPI: chatAPI,
                teamAPI: teamAPI,
                notificationCenter: notificationCenter,
                prefs: prefs,
                flow: flow,
                upcoming: upcoming,
                inbox: inbox,
                routines: routines,
                jobs: jobs,
                obvee: obvee,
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
                    notificationCenter.onNavigate = { [weak meetingsStore, weak upcoming] target in
                        DispatchQueue.main.async {
                            switch target {
                            case .meeting(let id):
                                meetingsStore?.openMeetingFromDeepLink(id: id)
                            case .recordEvent(let id, let title, let start, let end, let url):
                                upcoming?.pendingRecordEvent = upcoming?.event(id: id)
                                    ?? CalendarEvent(id: id, title: title, startTime: start, endTime: end, meetingUrl: url)
                            case .task, .inbox, .url:
                                // Tasks were removed from the app (as on desktop).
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
            flow.warmUp()
            Task { await upcoming.load() }
            Task { await inbox.refreshCount() }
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
        // Back in front: copy what the Action Button couldn't.
        if phase == .active { flow.copyPending() }
        guard case .signedIn = auth.state else { return }
        if phase == .active {
            Task { await realtime.connect() }
            Task { await upcoming.load() }
            flow.warmUp()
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
            flow.reset()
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
    }

    private func clearFeatureSnapshots() {
        LocalSnapshotCache.clear(keys: [MeetingsStore.cacheKey, "tasks.list"])
    }
}
