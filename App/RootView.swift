import Flow
import Obvee
import SwiftUI
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Profile
import Realtime
import Routines

struct RootView: View {
    private enum AppTab: Int, Hashable {
        case chat = 0
        case meetings = 1
        case flow = 2
        case profile = 3
        case record = 4
    }

    @Bindable var auth: AuthService
    var meetingsStore: MeetingsStore
    var chatHome: ChatConversation
    var chatClient: ChatClient
    var chatAPI: ChatAPI
    var teamAPI: TeamAPI
    @Bindable var notificationCenter: CBNotificationCenter
    @Bindable var prefs: SettingsPrefs
    var flow: FlowController
    var upcoming: UpcomingStore
    var inbox: InboxStore
    var routines: RoutinesStore
    var jobs: JobsStore
    var obvee: ObveeSession
    var makeRecordingSession: () -> RecordingSession
    var onSignOut: @MainActor () async -> Void
    var onDeleteAccount: @MainActor () async throws -> Void
    var onActiveRecordingChanged: ((RecordingSession?) -> Void)? = nil
    @SceneStorage("rootTab") private var selection: AppTab = Self.initialSelection()
    #if DEBUG
    private static var devFlowRan = false
    #endif
    @State private var recordingSession: RecordingSession?
    @State private var showInbox = false
    @State private var showObvee = false
    @State private var pendingRecord: PendingRecord?
    /// "Not now" on the expired-session sheet: keep browsing, with a banner
    /// to sign back in.
    @State private var expiredSheetDismissed = false
    /// Off until the session has been restored, so launch never crossfades.
    @State private var animatesAuthChanges = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func initialSelection() -> AppTab {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["CB_DEV_INITIAL_TAB"],
           let i = Int(raw),
           let tab = AppTab(rawValue: i),
           tab != .record {
            return tab
        }
        #endif
        return .chat
    }

    var body: some View {
        ZStack {
            // One `mainTabs` for signed-in, expired and signing back in, so an
            // expired session keeps every tab's navigation and scroll state.
            switch auth.state {
            case .restoring:
                CBColors.bg.ignoresSafeArea()
            case .signingIn where !auth.isReauthenticating, .signedOut:
                LoginScreen(auth: auth)
                    .transition(.opacity)
            case .signingIn, .signedIn, .sessionExpired:
                mainTabs
                    .transition(.opacity)
                    .sheet(isPresented: expiredSheetPresented) {
                        SessionExpiredSheet(
                            isSigningIn: auth.isReauthenticating,
                            errorMessage: auth.lastError.map(\.userMessage),
                            onDismiss: { expiredSheetDismissed = true },
                            onReauth: { Task { await auth.login() } }
                        )
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if needsReauth, expiredSheetDismissed { expiredBanner }
                    }
            }
        }
        .animation(animatesAuthChanges && !reduceMotion ? CBMotion.settle : nil, value: stateKey)
        .onAppear { animatesAuthChanges = stateKey != Self.restoringKey }
        .onChange(of: stateKey) { _, key in
            animatesAuthChanges = key != Self.restoringKey
            if !needsReauth { expiredSheetDismissed = false }
        }
    }

    /// Expired, or signing back in from there.
    private var needsReauth: Bool {
        if case .sessionExpired = auth.state { return true }
        return auth.isReauthenticating
    }

    /// Swiping the sheet away is "Not now".
    private var expiredSheetPresented: Binding<Bool> {
        Binding(
            get: { needsReauth && !expiredSheetDismissed },
            set: { if !$0, needsReauth { expiredSheetDismissed = true } }
        )
    }

    private var expiredBanner: some View {
        HStack(spacing: CBSpacing.s) {
            Image(systemName: "clock").foregroundStyle(CBColors.warning).accessibilityHidden(true)
            Text("You're signed out. Changes won't be saved.")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.fg)
            Spacer(minLength: 0)
            Button("Sign in") { Task { await auth.login() } }
                .font(.cb(size: 13, weight: .semibold))
                .foregroundStyle(CBColors.accent)
                .frame(minHeight: 44)
                .disabled(auth.isReauthenticating)
        }
        .padding(.horizontal, CBSpacing.page)
        .background(CBColors.cardElev)
    }

    // Record presents a cover. Never navigate to its placeholder, even for
    // one frame, or save it as the restored tab.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selection == .record ? .chat : selection },
            set: { tab in
                if tab == .record { record(nil) } else { selection = tab }
            }
        )
    }

    private var mainTabs: some View {
        TabView(selection: tabSelection) {
            // No badge on Collabute — inbox notifications belong on a (future)
            // Inbox tab, not on the AI assistant tab. A badge here would
            // only make sense if Collabute had an unread reply from the AI while
            // the tab was in the background; that flow doesn't exist yet.
            Tab("Collabute", systemImage: "sparkles", value: AppTab.chat) {
                ChatHomeScreen(
                    conversation: chatHome,
                    onConnect: { _ in selection = .profile },
                    today: AnyView(TodayMeetingsView(store: upcoming, onRecord: { record($0) })),
                    inboxBadge: inbox.unreadCount,
                    onInboxTap: { showInbox = true },
                    onObveeTap: { showObvee = true }
                )
                .sheet(isPresented: $showInbox, onDismiss: presentPendingRecordIfReady) {
                    ActivityScreen(inbox: inbox, routines: routines, jobs: jobs, onOpen: open, onOpenJob: openJob)
                        .presentationBackground(CBColors.bg)
                }
            }

            Tab("Meetings", systemImage: "waveform", value: AppTab.meetings) {
                MeetingsScreen(
                    store: meetingsStore,
                    makeRecordingSession: makeRecordingSession,
                    chatClient: chatClient,
                    chatAPI: chatAPI,
                    notificationCenter: notificationCenter,
                    onSettingsTap: { selection = .profile }
                )
            }
            .badge(notificationCenter.unseenMeetingEvents)

            Tab(value: AppTab.record) {
                Color.clear
            } label: {
                Label {
                    Text("Record")
                } icon: {
                    Image(systemName: "record.circle.fill")
                }
                .symbolRenderingMode(.palette)
                .foregroundStyle(CBColors.record)
            }

            Tab("Flow", systemImage: "mic", value: AppTab.flow) {
                FlowScreen(flow: flow)
            }

            Tab("Profile", systemImage: "person.circle", value: AppTab.profile) {
                ProfileScreen(auth: auth, teamAPI: teamAPI, prefs: prefs, onSignOut: onSignOut, onDeleteAccount: onDeleteAccount)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // The default accent is night lavender, which washes out on paper:
        // keep the themed token unless the user picked their own colour.
        .tint(prefs.accentHex.uppercased() == "B4A5F5" ? CBColors.accent : prefs.accentColor)
        .onChange(of: selection) { _, tab in
            if tab == .meetings { notificationCenter.clearMeetingBadge() }
        }
        // Obvee started by Hey Obvee, Control Center or Siri shows whenever the
        // app is in front while it runs, including when the intent opened the
        // app and Obvee went live before the scene was active.
        .onChange(of: obvee.phase.isLive) { showLiveObvee() }
        .onChange(of: scenePhase) { showLiveObvee() }
        .onAppear { showLiveObvee() }
        .fullScreenCover(isPresented: $showObvee, onDismiss: presentPendingRecordIfReady) {
            ObveeView(session: obvee)
        }
        // A meeting opened from a notification, the inbox or a link lands on
        // the Meetings tab from wherever the user is. `initial`: a tap that
        // cold-launched the app was set before the tabs appeared.
        .onChange(of: meetingsStore.pendingDeepLinkMeetingId, initial: true) { _, id in
            guard id != nil else { return }
            showInbox = false
            selection = .meetings
        }
        .onChange(of: notificationCenter.pendingTap, initial: true) { _, target in
            guard let target else { return }
            notificationCenter.pendingTap = nil
            open(target)
        }
        .fullScreenCover(item: $recordingSession) { session in
            RecordingScreen(session: session)
                .onAppear { onActiveRecordingChanged?(session) }
                .onChange(of: session.state) { _, _ in onActiveRecordingChanged?(session) }
                .onDisappear {
                    // A newer session may already be presented; only forget this one.
                    if recordingSession?.id == session.id {
                        recordingSession = nil
                        onActiveRecordingChanged?(nil)
                    }
                    Task { await meetingsStore.refresh() }
                }
        }
        #if DEBUG
        // CB_DEV_FLOW_SECONDS=N opens Flow, records N seconds and stops, for
        // testing the whole pipeline in the simulator.
        .task {
            if ProcessInfo.processInfo.environment["CB_DEV_INITIAL_TAB"] != nil {
                selection = Self.initialSelection()
            }
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_OBVEE"] == "1" {
                try? await Task.sleep(for: .seconds(1.5))
                showObvee = true
            }
            if ProcessInfo.processInfo.environment["CB_DEV_OPEN_INBOX"] == "1" {
                try? await Task.sleep(for: .seconds(1.5))
                showInbox = true
            }
            // CB_DEV_PASTE_WHILE_RECORDING=1: record with the real mic, and once
            // the app is in the background write the clipboard while the
            // microphone is still on.
            if ProcessInfo.processInfo.environment["CB_DEV_PASTE_WHILE_RECORDING"] == "1", !Self.devFlowRan {
                Self.devFlowRan = true
                try? await Task.sleep(for: .seconds(1))
                await flow.start(autoStop: false)
                try? await Task.sleep(for: .seconds(7))
                let marker = "paste test \(Int(Date.now.timeIntervalSince1970))"
                UIPasteboard.general.string = marker
                UserDefaults.standard.set(marker, forKey: "dev.pasteMarker")
                FlowDiagnostics.note("paste test while recording: wrote in state \(UIApplication.shared.applicationState.rawValue)")
                try? await Task.sleep(for: .seconds(1))
                await flow.stop()
                return
            }
            guard !Self.devFlowRan,
                  let raw = ProcessInfo.processInfo.environment["CB_DEV_FLOW_SECONDS"],
                  let seconds = Double(raw) else { return }
            Self.devFlowRan = true
            try? await Task.sleep(for: .seconds(1.5))
            selection = .flow
            // CB_DEV_FLOW_AUTOSTOP=1: as from the Action Button, stop when quiet.
            await flow.start(autoStop: ProcessInfo.processInfo.environment["CB_DEV_FLOW_AUTOSTOP"] == "1")
            try? await Task.sleep(for: .seconds(seconds))
            await flow.stop()
        }
        #endif
    }

    private func showLiveObvee() {
        if obvee.phase.isLive, scenePhase == .active { showObvee = true }
    }

    /// A job's receipt is its own chat session: open it on Home.
    private func openJob(_ job: AgentJob) {
        selection = .chat
        Task { await chatHome.openSession(id: job.conversationId, title: job.title) }
    }

    /// Where a notification tap or an inbox item leads.
    private func open(_ target: TapTarget) {
        switch target {
        case .meeting(let id):
            selection = .meetings
            meetingsStore.openMeetingFromDeepLink(id: id)
        case .url(let url):
            openURL(url)
        case .recordEvent(let id, let title, let start, let end, let url):
            record(upcoming.event(id: id) ?? CalendarEvent(id: id, title: title, startTime: start, endTime: end, meetingUrl: url))
        case .inbox, .task:
            // Tasks were removed from the app (as on desktop); the item is
            // still in the inbox.
            selection = .chat
            showInbox = true
        case .home:
            showInbox = false
            selection = .chat
        case .none:
            break
        }
    }

    private struct PendingRecord {
        let event: CalendarEvent?
    }

    /// Record a meeting; a calendar one is linked to its event, like desktop.
    /// One recording at a time: a reminder or the Record tab never replaces
    /// a recording that is starting, running or saving. Its full-screen
    /// recorder is already in front, so there's nothing else to show.
    /// If another modal (Inbox or Obvee) is currently presented, dismiss it
    /// first and present the recorder in its `onDismiss` so UIKit never
    /// drops the presentation and wedges `recordingSession`.
    private func record(_ event: CalendarEvent?) {
        guard recordingSession == nil, !RecordingSession.isInProgress else { return }
        if showInbox || showObvee {
            pendingRecord = PendingRecord(event: event)
            showInbox = false
            showObvee = false
            return
        }
        presentRecorder(event)
    }

    private func presentPendingRecordIfReady() {
        guard !showInbox, !showObvee, let queued = pendingRecord else { return }
        pendingRecord = nil
        guard recordingSession == nil, !RecordingSession.isInProgress else { return }
        presentRecorder(queued.event)
    }

    private func presentRecorder(_ event: CalendarEvent?) {
        let session = makeRecordingSession()
        session.calendarEvent = event
        recordingSession = session
    }

    private static let restoringKey = 4

    /// Stable animation key — collapses `AuthState` to a tag that SwiftUI can diff.
    private var stateKey: Int {
        switch auth.state {
        case .restoring:       return Self.restoringKey
        case .signedOut:       return 0
        case .signingIn:       return 1
        case .signedIn:        return 2
        case .sessionExpired:  return 3
        }
    }

    private var currentOrganizationName: String? {
        switch auth.state {
        case .signedIn(let user), .sessionExpired(let user):
            user.organizationName
        case .signedOut, .signingIn, .restoring:
            nil
        }
    }
}

#Preview {
    let auth = AuthService()
    let client = APIClient { nil }
    let chatClient = ChatClient { nil }
    let meetingsAPI = MeetingsAPI(client: client)
    return RootView(
        auth: auth,
        meetingsStore: MeetingsStore(api: meetingsAPI),
        chatHome: ChatConversation(scope: .home, client: chatClient, api: ChatAPI(client: client)),
        chatClient: chatClient,
        chatAPI: ChatAPI(client: client),
        teamAPI: TeamAPI(client: client),
        notificationCenter: CBNotificationCenter(),
        prefs: SettingsPrefs(),
        flow: FlowController(api: FlowAPI(client: client)),
        upcoming: UpcomingStore(api: meetingsAPI),
        inbox: InboxStore(client: client),
        routines: RoutinesStore(client: client),
        jobs: JobsStore(client: client),
        obvee: ObveeSession(api: ObveeAPI(client: client) { nil }),
        makeRecordingSession: { RecordingSession(api: meetingsAPI, tokenProvider: { nil }) },
        onSignOut: {},
        onDeleteAccount: {}
    )
    .preferredColorScheme(.dark)
}
