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
    @Bindable var auth: AuthService
    var meetingsStore: MeetingsStore
    var tasksStore: TasksStore
    var chatHomeSession: ChatSession
    var chatClient: ChatClient
    var teamAPI: TeamAPI
    @Bindable var notificationCenter: CBNotificationCenter
    @Bindable var prefs: SettingsPrefs
    var makeRecordingSession: () -> RecordingSession
    @State private var selection: Int = Self.initialSelection()

    private static func initialSelection() -> Int {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["CB_DEV_INITIAL_TAB"],
           let i = Int(raw), (0...3).contains(i) {
            return i
        }
        #endif
        return 0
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
        .animation(.easeInOut(duration: 0.25), value: stateKey)
    }

    private var mainTabs: some View {
        TabView(selection: $selection) {
            Tab("Meetings", systemImage: "waveform", value: 0) {
                MeetingsScreen(
                    store: meetingsStore,
                    makeRecordingSession: makeRecordingSession,
                    chatClient: chatClient,
                    notificationCenter: notificationCenter,
                    onSettingsTap: { selection = 3 }
                )
            }
            .badge(notificationCenter.unseenMeetingEvents)

            // No badge on Chat — inbox notifications belong on a (future)
            // Inbox tab, not on the AI assistant tab. A badge here would
            // only make sense if Chat had an unread reply from the AI while
            // the tab was in the background; that flow doesn't exist yet.
            Tab("Chat", systemImage: "sparkles", value: 1) {
                ChatHomeScreen(session: chatHomeSession)
            }

            Tab("Tasks", systemImage: "checkmark.circle", value: 2) {
                TasksScreen(
                    store: tasksStore,
                    chatClient: chatClient,
                    onSettingsTap: { selection = 3 }
                )
            }
            .badge(notificationCenter.unseenTaskEvents)

            Tab("Profile", systemImage: "person.circle", value: 3) {
                ProfileScreen(auth: auth, teamAPI: teamAPI, prefs: prefs)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: selection) { _, newTab in
            switch newTab {
            case 0: notificationCenter.clearMeetingBadge()
            case 2: notificationCenter.clearTaskBadge()
            default: break
            }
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
        makeRecordingSession: { RecordingSession(api: meetingsAPI, tokenProvider: { nil }) }
    )
    .preferredColorScheme(.dark)
}
