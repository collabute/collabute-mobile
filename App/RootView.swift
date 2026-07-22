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
import InboxUI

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
    @Bindable var inboxStore: InboxStore
    var chatHomeSession: ChatSession
    var chatClient: ChatClient
    var teamAPI: TeamAPI
    @Bindable var notificationCenter: CBNotificationCenter
    @Bindable var prefs: SettingsPrefs
    @Binding var pendingDeepLink: TapTarget?
    var makeRecordingSession: () -> RecordingSession
    var onSignOut: @MainActor () async -> Void
    @State private var selection: AppTab = Self.initialSelection()
    @State private var recordingSession: RecordingSession?
    @State private var showInbox = false
    @Environment(\.openURL) private var openURL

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
        .onAppear(perform: routePendingDeepLinkIfPossible)
        .onChange(of: pendingDeepLink) { _, _ in
            routePendingDeepLinkIfPossible()
        }
        .onChange(of: stateKey) { _, _ in
            routePendingDeepLinkIfPossible()
        }
    }

    private var mainTabs: some View {
        TabView(selection: $selection) {
            // Inbox lives beside the profile avatar in the Collabute header so
            // the system tab bar remains the native five-destination Liquid
            // Glass layout approved for Option A.
            Tab("Collabute", systemImage: "sparkles", value: AppTab.chat) {
                ChatHomeScreen(
                    session: chatHomeSession,
                    inboxUnread: inboxStore.unreadCount ?? notificationCenter.unreadInbox,
                    profileName: currentProfileName,
                    onInboxTap: { showInbox = true },
                    onProfileTap: { selection = .profile },
                    onTaskTap: { id in route(.task(id: id)) },
                    onMeetingTap: { id in route(.meeting(id: id)) }
                )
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
                    onSettingsTap: { selection = .profile },
                    onExtractFromMeeting: { selection = .meetings }
                )
            }
            .badge(notificationCenter.unseenTaskEvents)

            Tab("Profile", systemImage: "person.circle", value: AppTab.profile) {
                ProfileScreen(auth: auth, teamAPI: teamAPI, prefs: prefs, onSignOut: onSignOut)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sensoryFeedback(.selection, trigger: selection)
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
        .sheet(isPresented: $showInbox) {
            InboxScreen(store: inboxStore, onNavigate: routeFromInbox)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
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

    private var currentProfileName: String {
        switch auth.state {
        case .signedIn(let user), .sessionExpired(let user):
            return user.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? user.email
        case .signedOut, .signingIn:
            return "Profile"
        }
    }

    private func routePendingDeepLinkIfPossible() {
        guard stateKey == 2 || stateKey == 3, let target = pendingDeepLink else { return }
        pendingDeepLink = nil
        route(target)
    }

    private func route(_ target: TapTarget) {
        switch target {
        case .meeting(let id):
            showInbox = false
            selection = .meetings
            meetingsStore.openMeetingFromDeepLink(id: id)
        case .task(let id):
            showInbox = false
            selection = .tasks
            tasksStore.pendingDeepLinkTaskId = id
        case .inbox:
            selection = .chat
            showInbox = true
        case .url(let url):
            route(url: url)
        }
    }

    private func routeFromInbox(_ target: InboxNavigationTarget) {
        switch target {
        case .meeting(let id):
            route(.meeting(id: id))
        case .task(let id):
            route(.task(id: id))
        case .suggestion(let id):
            showInbox = false
            selection = .tasks
            tasksStore.pendingDeepLinkSuggestionId = id
        case .externalURL(let url):
            guard url.scheme?.lowercased() == "https" else { return }
            openURL(url)
        case .appPath(let path):
            route(appPath: path)
        }
    }

    private func route(url: URL) {
        if url.scheme?.lowercased() == "https" {
            openURL(url)
            return
        }
        guard url.scheme?.lowercased() == "collabute-mobile" else { return }
        let host = url.host.map { "/\($0)" } ?? ""
        route(appPath: host + url.path)
    }

    private func route(appPath: String) {
        let segments = appPath.split(separator: "/").map(String.init)
        guard let first = segments.first else { return }
        switch first.lowercased() {
        case "meeting", "meetings":
            if segments.count > 1 { route(.meeting(id: segments[1])) }
        case "task", "tasks":
            if segments.count > 1 { route(.task(id: segments[1])) }
        case "suggestion", "suggestions":
            if segments.count > 1 {
                routeFromInbox(.suggestion(id: segments[1]))
            }
        case "inbox":
            route(.inbox)
        default:
            break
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
        inboxStore: InboxStore(repository: InboxAPI(client: client)),
        chatHomeSession: ChatSession(client: chatClient, endpoint: .general, suggestions: ChatSession.homeSuggestions),
        chatClient: chatClient,
        teamAPI: TeamAPI(client: client),
        notificationCenter: CBNotificationCenter(),
        prefs: SettingsPrefs(),
        pendingDeepLink: .constant(nil),
        makeRecordingSession: { RecordingSession(api: meetingsAPI, tokenProvider: { nil }) },
        onSignOut: {}
    )
    .preferredColorScheme(.dark)
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
