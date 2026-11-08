import SwiftUI
import DesignSystem
import Auth
import Networking
import Chat
import Meetings
import Tasks
import Profile
import Realtime

struct RootView: View {
    private enum AppTab: Int, Hashable {
        case chat = 0
        case meetings = 1
        case tasks = 2
        case profile = 3
        case record = 4
    }

    @Bindable var auth: AuthService
    var meetingsStore: MeetingsStore
    var tasksStore: TasksStore
    var chatHomeSession: ChatSession
    var chatClient: ChatClient
    var teamAPI: TeamAPI
    @Bindable var notificationCenter: CBNotificationCenter
    @Bindable var prefs: SettingsPrefs
    var makeRecordingSession: () -> RecordingSession
    var onSignOut: @MainActor () async -> Void
    @State private var selection: AppTab = Self.initialSelection()
    @State private var recordingSession: RecordingSession?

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
            switch auth.state {
            case .signedOut, .signingIn:
                LoginScreen(auth: auth)
                    .transition(.opacity)

            case .signedIn:
                mainTabs
                    .transition(.opacity)

            case .sessionExpired:
                mainTabs
                    .overlay(alignment: .bottom) {
                        Color.black.opacity(0.55)
                            .ignoresSafeArea()
                            .overlay(alignment: .bottom) {
                                SessionExpiredSheet(
                                    onDismiss: { /* keep UI but block actions until re-auth */ },
                                    onReauth: { Task { await auth.login() } }
                                )
                            }
                            .transition(.opacity)
                    }
            }
        }
        .animation(CBMotion.settle, value: stateKey)
    }

    private var mainTabs: some View {
        TabView(selection: $selection) {
            // No badge on Collabute — inbox notifications belong on a (future)
            // Inbox tab, not on the AI assistant tab. A badge here would
            // only make sense if Collabute had an unread reply from the AI while
            // the tab was in the background; that flow doesn't exist yet.
            Tab("Collabute", systemImage: "sparkles", value: AppTab.chat) {
                ChatHomeScreen(session: chatHomeSession)
            }

            Tab("Meetings", systemImage: "waveform", value: AppTab.meetings) {
                MeetingsScreen(
                    store: meetingsStore,
                    makeRecordingSession: makeRecordingSession,
                    chatClient: chatClient,
                    notificationCenter: notificationCenter,
                    onSettingsTap: { selection = .profile }
                )
            }
            .badge(notificationCenter.unseenMeetingEvents)

            Tab(value: AppTab.record) {
                Color.clear  // never shown — tap bounces back to previous tab
            } label: {
                Label {
                    Text("Record")
                } icon: {
                    Image(systemName: "record.circle.fill")
                }
                .symbolRenderingMode(.palette)
                .foregroundStyle(CBColors.record)
            }

            Tab("Tasks", systemImage: "checkmark.circle", value: AppTab.tasks) {
                TasksScreen(
                    store: tasksStore,
                    chatClient: chatClient,
                    onSettingsTap: { selection = .profile }
                )
            }
            .badge(notificationCenter.unseenTaskEvents)

            Tab("Profile", systemImage: "person.circle", value: AppTab.profile) {
                ProfileScreen(auth: auth, teamAPI: teamAPI, prefs: prefs, onSignOut: onSignOut)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: selection) { old, newTab in
            if newTab == .record {
                recordingSession = makeRecordingSession()
                withAnimation(CBMotion.fast) { selection = old }
                return
            }
            switch newTab {
            case .meetings: notificationCenter.clearMeetingBadge()
            case .tasks: notificationCenter.clearTaskBadge()
            default: break
            }
        }
        .fullScreenCover(item: $recordingSession) { session in
            RecordingScreen(session: session)
                .onDisappear {
                    recordingSession = nil
                    Task { await meetingsStore.refresh() }
                }
        }
        .onAppear(perform: updateChatHomeSuggestions)
        .onChange(of: currentOrganizationName) { _, _ in
            updateChatHomeSuggestions()
        }
    }

    /// Stable animation key — collapses `AuthState` to a tag that SwiftUI can diff.
    private var stateKey: Int {
        switch auth.state {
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
        case .signedOut, .signingIn:
            nil
        }
    }

    private func updateChatHomeSuggestions() {
        chatHomeSession.updateSuggestions(
            ChatSession.homeSuggestions(organizationName: currentOrganizationName)
        )
    }
}

#Preview {
    let auth = AuthService()
    let client = APIClient { nil }
    let chatClient = ChatClient { nil }
    let meetingsAPI = MeetingsAPI(client: client)
    let tasksAPI = TasksAPI(client: client)
    return RootView(
        auth: auth,
        meetingsStore: MeetingsStore(api: meetingsAPI),
        tasksStore: TasksStore(api: tasksAPI),
        chatHomeSession: ChatSession(client: chatClient, endpoint: .general, suggestions: ChatSession.homeSuggestions),
        chatClient: chatClient,
        teamAPI: TeamAPI(client: client),
        notificationCenter: CBNotificationCenter(),
        prefs: SettingsPrefs(),
        makeRecordingSession: { RecordingSession(api: meetingsAPI, tokenProvider: { nil }) },
        onSignOut: {}
    )
    .preferredColorScheme(.dark)
}
