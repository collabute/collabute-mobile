import Flow
import Obvee
import Routines
import SwiftUI
import UIKit
import UserNotifications
import Audio
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Profile
import Realtime

/// Everything that holds one account's data in memory. Replaced wholesale on
/// sign-out and on an account switch, so the next account starts empty.
@MainActor
final class AccountStores {
    let meetings: MeetingsStore
    let chatHome: ChatConversation
    let upcoming: UpcomingStore
    let inbox: InboxStore
    let routines: RoutinesStore
    let jobs: JobsStore

    init(apiClient: APIClient, meetingsAPI: MeetingsAPI, chatClient: ChatClient, chatAPI: ChatAPI) {
        meetings = MeetingsStore(api: meetingsAPI)
        chatHome = ChatConversation(scope: .home, client: chatClient, api: chatAPI)
        upcoming = UpcomingStore(api: meetingsAPI)
        inbox = InboxStore(client: apiClient)
        routines = RoutinesStore(client: apiClient)
        jobs = JobsStore(client: apiClient)
    }

    /// Realtime events reach the current stores only.
    func wire(_ center: CBNotificationCenter) {
        center.onInboxNotification = { [weak inbox] item in inbox?.insert(item) }
        center.onMeetingStatusChange = { [weak meetings] change in
            meetings?.applyStatusChange(change)
            Task { await meetings?.refresh() }
        }
        center.onMeetingOverviewCompleted = { [weak meetings] overview in
            meetings?.applyOverviewCompleted(overview)
            Task { await meetings?.refresh() }
        }
    }
}

/// Reference holder so background WatchConnectivity callbacks created in
/// `CollabuteApp.init()` always read the active account's stores even after
/// sign-out replaces them.
@MainActor
final class StoresBox {
    var current: AccountStores
    init(_ current: AccountStores) { self.current = current }
}

@main
struct CollabuteApp: App {
    @UIApplicationDelegateAdaptor(CollabuteAppDelegate.self) private var appDelegate

    @State private var auth: AuthService
    @State private var stores: AccountStores
    private let storesBox: StoresBox
    @State private var notificationCenter: CBNotificationCenter
    @State private var realtime: RealtimeEventsClient
    @State private var pushService: PushService
    @State private var teamAPI: TeamAPI
    @State private var prefs: SettingsPrefs
    /// The signed-in account (`user|cache owner`) the in-memory stores belong to.
    @State private var activeAccount: String?
    @State private var signOutTask: Task<Void, Never>?
    @State private var isDeletingAccount = false
    @State private var flow: FlowController
    @State private var obvee: ObveeSession
    private let watchBridge: WatchCompanionBridge
    private let apiClient: APIClient
    private let meetingsAPI: MeetingsAPI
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

        CBLandscapeImages.prewarm()
        let auth = AuthService()
        // One token source for every client: refreshed first when it has
        // expired, so a request after a suspension doesn't start with a 401.
        // Weak: these clients live for the app's lifetime.
        let tokenProvider: TokenProvider = { [weak auth] in
            await auth?.validAccessToken()
        }
        // Every client that sends the token asks the session about a 401, so a
        // revoked session refreshes or prompts sign-in the same way everywhere.
        let unauthorizedHandler: UnauthorizedHandler = { [weak auth] rejected in
            await auth?.handleUnauthorized(rejectedToken: rejected) ?? .rejected
        }
        let apiClient = APIClient(tokenProvider: tokenProvider, unauthorizedHandler: unauthorizedHandler)
        let meetingsAPI = MeetingsAPI(client: apiClient)
        let chatClient = ChatClient(tokenProvider: tokenProvider, unauthorizedHandler: unauthorizedHandler)
        let chatAPI = ChatAPI(client: apiClient)
        UpcomingStore.registerNotificationCategory()
        let notificationCenter = CBNotificationCenter()
        let realtime = RealtimeEventsClient(tokenProvider: tokenProvider)
        // PushService queries the prefs provider on every push, so toggling
        // a notification switch in Settings affects the next delivery without
        // any restart. `[prefs]` captures the class instance by reference.
        // It becomes the notification delegate here, before launch finishes,
        // so a tap that launches the app is not lost.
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
        // Diagnostics write to disk synchronously: keep that off the first frame.
        let launchState = UIApplication.shared.applicationState.rawValue
        Task.detached(priority: .utility) { FlowDiagnostics.note("app launched, state \(launchState)") }
        // A Flow island left open by a run iOS suspended.
        FlowController.endStaleActivities(except: nil)
        // The Action Button, Control Center and Siri reach Flow through these.
        // Launched in the background, the app hasn't restored its session yet.
        // The login is restored while the microphone starts, not before it:
        // iOS only lets a background app start recording right away.
        flow.beforeConnect = { [weak auth] in
            guard let auth else { return }
            switch auth.state {
            case .signedOut, .restoring: await auth.restore()
            case .signingIn, .signedIn, .sessionExpired: break
            }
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

        let stores = AccountStores(apiClient: apiClient, meetingsAPI: meetingsAPI, chatClient: chatClient, chatAPI: chatAPI)
        stores.wire(notificationCenter)

        // AuthService restores cached sign-in synchronously so mainTabs mounts
        // on frame 1. Scope the stores to that account synchronously too, so
        // MeetingsScreen's first load uses the right cacheOwner and generation
        // instead of getting cancelled when `.task` runs `beginAccount`.
        var initialAccount: String?
        if case .signedIn(let user) = auth.state {
            let owner = user.organizationId ?? user.id
            initialAccount = "\(user.id)|\(owner)"
            VoiceConsent.shared.signedIn(accountId: user.id)
            stores.meetings.setAccount(userId: user.id, organizationId: user.organizationId)
        }

        _auth = State(initialValue: auth)
        _stores = State(initialValue: stores)
        let storesBox = StoresBox(stores)
        self.storesBox = storesBox
        self.watchBridge = WatchCompanionBridge(
            auth: auth,
            flow: flow,
            prefs: prefs,
            storesProvider: { storesBox.current }
        )
        _activeAccount = State(initialValue: initialAccount)
        _notificationCenter = State(initialValue: notificationCenter)
        _realtime = State(initialValue: realtime)
        _pushService = State(initialValue: pushService)
        _teamAPI = State(initialValue: teamAPI)
        _prefs = State(initialValue: prefs)
        _flow = State(initialValue: flow)
        self.apiClient = apiClient
        self.meetingsAPI = meetingsAPI
        self.chatClient = chatClient
        self.chatAPI = chatAPI
        let obvee = ObveeSession(api: ObveeAPI(client: apiClient, tokenProvider: tokenProvider, unauthorizedHandler: unauthorizedHandler))
        _obvee = State(initialValue: obvee)
        // The Action Button, Control Center and Siri reach Obvee through these.
        obvee.beforeConnect = { [weak auth] in
            guard let auth else { return }
            switch auth.state {
            case .signedOut, .restoring: await auth.restore()
            case .signingIn, .signedIn, .sessionExpired: break
            }
            await auth.ensureFreshToken()
        }
        obvee.diagnostics = { FlowDiagnostics.note($0) }
        ObveeIntentBridge.toggle = { [obvee] in
            FlowDiagnostics.note("intent: obvee toggle, phase \(obvee.phase)")
            await obvee.toggle()
            return obvee.blockedInBackground
        }
        ObveeIntentBridge.stop = { [obvee] in obvee.stop(reason: nil) }
        // RecordingSession snapshots prefs at start-time; the closure here
        // reads the latest values at each new recording.
        self.makeRecordingSession = { [prefs] in
            RecordingSession(
                api: meetingsAPI,
                tokenProvider: tokenProvider,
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

        // Bridge delegate → service so APNs callbacks flow through.
        CollabuteAppDelegate.pushService = pushService
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                auth: auth,
                meetingsStore: stores.meetings,
                chatHome: stores.chatHome,
                chatClient: chatClient,
                chatAPI: chatAPI,
                teamAPI: teamAPI,
                notificationCenter: notificationCenter,
                prefs: prefs,
                flow: flow,
                upcoming: stores.upcoming,
                inbox: stores.inbox,
                routines: stores.routines,
                jobs: stores.jobs,
                obvee: obvee,
                makeRecordingSession: makeRecordingSession,
                onSignOut: performSignOut,
                onDeleteAccount: deleteAccount,
                onActiveRecordingChanged: { session in
                    watchBridge.activeRecording = session
                }
            )
                .preferredColorScheme(prefs.preferredColorScheme)
                .tint(prefs.accentColor)
                #if DEBUG
                // CB_DEV_ORIENTATION=landscape rotates the app on launch (simulator tests).
                .task {
                    guard ProcessInfo.processInfo.environment["CB_DEV_ORIENTATION"] == "landscape" else { return }
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                    }
                }
                #endif
                .onOpenURL { url in
                    #if DEBUG
                    if url.host == "dev", url.pathComponents.dropFirst().first == "meeting",
                       let id = url.pathComponents.last,
                       !id.isEmpty,
                       id.rangeOfCharacter(from: .alphanumerics.inverted) == nil {
                        stores.meetings.openMeetingFromDeepLink(id: id)
                        return
                    }
                    #endif
                    // Only the callback of a sign-in in progress is honored; any
                    // other collabute-mobile:// link is ignored.
                    guard AuthService.isAuthCallbackURL(url), auth.isAwaitingCallback else { return }
                    Task {
                        do {
                            try await auth.handleCallback(url: url)
                        } catch {
                            auth.markCallbackError(error)
                        }
                    }
                }
                .onChange(of: auth.state) { _, newState in
                    handleAuthChange(newState)
                    Task { await watchBridge.syncFreshContext() }
                }
                .onChange(of: stores.upcoming.events) { _, _ in
                    watchBridge.syncContext()
                }
                .onChange(of: VoiceConsent.shared.isGranted) { _, _ in
                    watchBridge.syncContext()
                }
                .onChange(of: watchPrefsDigest) { _, _ in
                    watchBridge.syncContext()
                }
                .onChange(of: scenePhase) { _, newPhase in handleScenePhase(newPhase) }
                .onChange(of: realtime.state) { old, new in
                    // Meeting events sent while the socket was down are lost.
                    guard new == .connected, old != .connected, case .signedIn = auth.state else { return }
                    let stores = stores
                    Task { await stores.meetings.refreshIfStale() }
                }
                .onChange(of: stores.inbox.unreadCount) { _, count in
                    guard case .signedIn = auth.state else { return }
                    Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
                }
                .task {
                    await auth.restore()
                    handleAuthChange(auth.state)
                    await watchBridge.syncFreshContext()
                }
                .task {
                    // One subscription for the app's lifetime: the stream stays
                    // open across disconnects, sign-outs and reconnects.
                    for await event in realtime.events() {
                        notificationCenter.ingest(event)
                    }
                }
        }
    }

    // MARK: - Lifecycle

    private var watchPrefsDigest: [Bool] {
        [prefs.autoTranscribe, prefs.diarize, prefs.hiFi, prefs.autoSummary, prefs.extractActions, prefs.pushTasks]
    }

    private func handleAuthChange(_ newState: AuthState) {
        switch newState {
        case .signedIn(let user):
            beginAccount(user)
            #if DEBUG
            // The fake preview session has no tokens: skip sockets and the push prompt.
            if ProcessInfo.processInfo.environment["CB_DEV_FAKE_SESSION"] == "1" { return }
            #endif
            flow.warmUp()
            RecordingSession.resumePendingMeetingEnds(accountId: user.id, api: meetingsAPI)
            let stores = stores
            Task { await stores.upcoming.load() }
            Task { await stores.inbox.refreshCount() }
            Task {
                if scenePhase != .background { await realtime.connect() }
                // No prompt here: Activity and Settings › Notifications ask in
                // context. This only re-registers a device that already allowed it.
                await pushService.registerIfAuthorized()
            }
        case .signedOut:
            realtime.disconnect()
            notificationCenter.clearAll()
            notificationCenter.pendingTap = nil
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            if activeAccount != nil { endAccount() }
        case .sessionExpired:
            // The account is kept until the next sign-in shows whether it changed.
            realtime.disconnect()
            notificationCenter.clearAll()
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
        case .signingIn, .restoring:
            break
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        // Back in front: copy what the Action Button or Watch couldn't.
        if phase == .active {
            flow.copyPending()
            watchBridge.appBecameActive()
        }
        guard case .signedIn = auth.state else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["CB_DEV_FAKE_SESSION"] == "1" { return }
        #endif
        switch phase {
        case .active:
            let stores = stores
            Task { await realtime.connect() }
            Task { await stores.meetings.refreshIfStale() }
            Task { await stores.upcoming.load() }
            Task { await stores.inbox.refreshCount() }
            Task { await watchBridge.syncFreshContext() }
            flow.warmUp()
        case .background:
            // iOS suspends the app shortly; a socket left open would look
            // connected on return while it is dead. Push covers the gap.
            realtime.disconnect()
        default:
            break
        }
    }

    private func performSignOut() async {
        guard signOutTask == nil, !isDeletingAccount else { return }
        let task = Task { @MainActor in
            await unregisterPush()
            endSession()
        }
        signOutTask = task
        await task.value
        signOutTask = nil
    }

    /// Push is unregistered first, while the account can still authenticate.
    /// Once the DELETE succeeds the session ends locally in the same step, so
    /// nothing else calls the gateway with the dead account's token (a 401
    /// there would refresh, fail, and flash "Session expired").
    private func deleteAccount() async throws {
        guard signOutTask == nil, !isDeletingAccount else { return }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        await unregisterPush()
        do {
            try await teamAPI.deleteAccount()
        } catch {
            let pushService = pushService
            Task { await pushService.registerIfAuthorized() }
            throw error
        }
        endSession()
    }

    /// Tells the gateway to stop pushing to this device. Bounded, so a dead
    /// network never holds sign-out hostage; on failure the token stays
    /// persisted and the next account's registration rebinds it.
    private func unregisterPush() async {
        let pushService = pushService
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await pushService.unregister() }
            group.addTask { try? await Task.sleep(for: .seconds(5)) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Ends the session on this device only, with no network calls.
    private func endSession() {
        realtime.disconnect()
        obvee.stop(reason: nil)
        SettingsDataCache.clearAll()
        clearFeatureSnapshots()
        endAccount()
        auth.signOut()
    }

    private func beginAccount(_ user: AuthUser) {
        let owner = user.organizationId ?? user.id
        let account = "\(user.id)|\(owner)"
        if let activeAccount, activeAccount != account {
            SettingsDataCache.clearAll()
            clearFeatureSnapshots()
            endAccount()
        }
        activeAccount = account
        VoiceConsent.shared.signedIn(accountId: user.id)
        stores.meetings.setAccount(userId: user.id, organizationId: user.organizationId)
    }

    /// Drops everything the previous account left in this process and on the
    /// device outside the Keychain: in-memory stores, dictation history,
    /// delivered and scheduled notifications, and the badge.
    private func endAccount() {
        activeAccount = nil
        stores.chatHome.stop()
        flow.reset()
        flow.clearHistory()
        obvee.reset()
        VoiceConsent.shared.signedOut()
        notificationCenter.clearAll()
        notificationCenter.pendingTap = nil
        stores.meetings.reset()
        stores.upcoming.reset()
        let fresh = AccountStores(apiClient: apiClient, meetingsAPI: meetingsAPI, chatClient: chatClient, chatAPI: chatAPI)
        fresh.wire(notificationCenter)
        stores = fresh
        storesBox.current = fresh
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        Task { try? await center.setBadgeCount(0) }
    }

    private func clearFeatureSnapshots() {
        LocalSnapshotCache.clear(keys: [MeetingsStore.cacheKey, "tasks.list"])
    }
}
