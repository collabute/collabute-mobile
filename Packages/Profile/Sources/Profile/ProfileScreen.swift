import SwiftUI
import DesignSystem
import OSLog
import Auth

private let profileLog = Logger(subsystem: "com.collabute.mobile", category: "Profile")

public struct ProfileScreen: View {
    let auth: AuthService
    let teamAPI: TeamAPI
    @State private var prefs: SettingsPrefs
    @State private var permissions = PermissionsService()
    @State private var members: [TeamMember] = []
    @State private var isLoadingMembers = false

    public init(auth: AuthService, teamAPI: TeamAPI, prefs: SettingsPrefs = SettingsPrefs()) {
        self.auth = auth
        self.teamAPI = teamAPI
        _prefs = State(initialValue: prefs)
    }

    @State private var path: [ProfileRoute] = []

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    #if DEBUG
                    debugBanner
                    #endif
                    header
                    hero
                    groups
                    footerVersion
                    Color.clear.frame(height: 120)
                }
            }
            .background(CBColors.bg.ignoresSafeArea())
            .navigationBarHidden(true)
            .navigationDestination(for: ProfileRoute.self) { route in
                route.view(prefs: prefs, permissions: permissions, auth: auth, teamAPI: teamAPI, members: members, path: $path)
                    .onAppear { profileLog.info("destination appeared route=\(String(describing: route), privacy: .public)") }
            }
        }
        .enableInteractiveSwipeBack()
        .onChange(of: path) { _, newValue in
            profileLog.info("path changed → depth=\(newValue.count) top=\(String(describing: newValue.last), privacy: .public)")
        }
        .onAppear {
            profileLog.info("ProfileScreen appeared (initial path depth=\(path.count))")
            permissions.refresh()
            Task { await loadMembers() }
        }
        .task {
            #if DEBUG
            if let raw = ProcessInfo.processInfo.environment["CB_DEV_PROFILE_ROUTE"],
               let route = ProfileRoute(debugName: raw) {
                // Settings is a natural parent; push it first so Back works.
                switch route {
                case .appearance, .recording, .notifications, .ai, .integrations:
                    path = [.settings, route]
                default:
                    path = [route]
                }
            }
            #endif
        }
    }

    // MARK: - Sections

    @State private var showEditProfile = false

    private var currentUser: AuthUser? {
        switch auth.state {
        case .signedIn(let u), .sessionExpired(let u): return u
        default: return nil
        }
    }

    #if DEBUG
    /// A bright bypass test button outside SettingsGroup, GlassSurface, and
    /// every other custom container. If THIS pushes a screen but the rows
    /// below don't, the issue is the row containers. If THIS doesn't push
    /// either, the issue is the NavigationStack/path/destination wiring.
    private var debugBanner: some View {
        VStack(spacing: 8) {
            Button {
                profileLog.info("DEBUG bypass tap — push .settings via top button")
                path.append(.settings)
            } label: {
                Text("DEBUG: tap to push Settings")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            Text("path depth: \(path.count) · auth: \(authStateLabel)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(CBColors.muted)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var authStateLabel: String {
        switch auth.state {
        case .signedOut: return "signedOut"
        case .signingIn: return "signingIn"
        case .signedIn: return "signedIn"
        case .sessionExpired: return "sessionExpired"
        }
    }
    #endif

    private var header: some View {
        HStack {
            Spacer().frame(width: 38, height: 38)
            Spacer()
            Text("Profile")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Spacer()
            GlassPillButton(systemImage: "pencil") { showEditProfile = true }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .confirmationDialog("Edit profile", isPresented: $showEditProfile, titleVisibility: .visible) {
            Button("Name") {}
            Button("Photo") {}
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Profile editing is coming soon.")
        }
    }

    private var displayName: String {
        currentUser?.name ?? currentUser?.email ?? "—"
    }
    private var displayEmail: String {
        currentUser?.email ?? "—"
    }
    private var displayRole: String? {
        currentUser?.role?.capitalized
    }
    private var displayPlan: String? {
        currentUser?.plan?.capitalized
    }

    private var hero: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [CBColors.accent, CBColors.purple],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 74, height: 74)
                    .shadow(color: CBColors.accent.opacity(0.4), radius: 14, y: 8)
                Text(String(displayName.prefix(1)))
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(CBColors.fg)
                Text(displayEmail)
                    .font(.system(size: 13))
                    .foregroundStyle(CBColors.muted)
                HStack(spacing: 6) {
                    if let displayRole {
                        Chip(displayRole, tint: .accent)
                    }
                    if let displayPlan {
                        Chip(displayPlan, tint: .muted)
                    }
                }
                .padding(.top, 6)
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 22)
    }

    private var groups: some View {
        VStack(spacing: 0) {
            SettingsGroup(label: "Workspace") {
                if let orgName = currentUser?.organizationName {
                    pushRow(
                        systemImage: "folder",
                        title: orgName,
                        detail: "Workspace",
                        route: .members
                    )
                }
                pushRow(
                    systemImage: "person.2",
                    title: "Team members",
                    detail: isLoadingMembers ? "Loading…" : "\(members.count) members",
                    route: .members
                )
                pushRow(
                    systemImage: "sparkles",
                    title: "Plan & billing",
                    detail: displayPlan ?? "View plan",
                    route: .billing
                )
            }

            SettingsGroup(label: "Preferences") {
                pushRow(
                    systemImage: "gearshape",
                    title: "Settings",
                    detail: "Theme, notifications, recording",
                    route: .settings
                )
                pushRow(
                    systemImage: "mic",
                    title: "Permissions",
                    detail: "Mic, notifications, calendar",
                    route: .permissions
                )
                SettingsRow(
                    systemImage: "clock",
                    title: TimeZone.current.identifier.replacingOccurrences(of: "_", with: " "),
                    detail: "Detected from device"
                ) { EmptyView() }
            }

            SettingsGroup(label: "Support") {
                SettingsRow(systemImage: "bubble.left",    title: "Help center",      action: {}) { SettingsChevron() }
                SettingsRow(systemImage: "envelope",       title: "Send feedback",    action: {}) { SettingsChevron() }
                SettingsRow(
                    systemImage: "square.and.arrow.up",
                    title: "Invite teammate",
                    detail: "Share Collabute",
                    action: {}
                ) { SettingsChevron() }
            }

            SettingsGroup {
                SettingsRow(
                    systemImage: "xmark.circle",
                    title: "Sign out",
                    danger: true,
                    action: {
                        profileLog.info("tap → signOut")
                        auth.signOut()
                    }
                ) { EmptyView() }
            }
        }
    }

    /// Tappable row that mutates the navigation path directly.
    /// Uses .onTapGesture rather than Button — across builds 5–8 the Button
    /// wrapper was silently non-interactive on iOS 26 inside SettingsGroup.
    /// .onTapGesture binds the gesture directly to the row's contentShape so
    /// there's no Button label/style indirection that can be eaten.
    private func pushRow(
        systemImage: String,
        title: String,
        detail: String?,
        route: ProfileRoute
    ) -> some View {
        SettingsRow(
            systemImage: systemImage,
            title: title,
            detail: detail
        ) { SettingsChevron() }
        .contentShape(Rectangle())
        .onTapGesture {
            profileLog.info("tap → \(String(describing: route), privacy: .public)")
            path.append(route)
        }
    }

    private var footerVersion: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return Text("Collabute for iOS · \(version) (\(build))")
            .font(.system(size: 11))
            .foregroundStyle(CBColors.muted)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 20)
    }

    private func loadMembers() async {
        isLoadingMembers = true
        defer { isLoadingMembers = false }
        do {
            members = try await teamAPI.listMembers()
        } catch {
            // Silently fail — the UI shows a fallback state.
        }
    }
}

// MARK: - Routes

public enum ProfileRoute: Hashable {
    case settings
    case appearance
    case recording
    case notifications
    case ai
    case integrations
    case permissions
    case members
    case billing

    init?(debugName: String) {
        switch debugName {
        case "settings":      self = .settings
        case "appearance":    self = .appearance
        case "recording":     self = .recording
        case "notifications": self = .notifications
        case "ai":            self = .ai
        case "integrations":  self = .integrations
        case "permissions":   self = .permissions
        default:              return nil
        }
    }

    @MainActor
    @ViewBuilder
    func view(
        prefs: SettingsPrefs,
        permissions: PermissionsService,
        auth: AuthService,
        teamAPI: TeamAPI,
        members: [TeamMember],
        path: Binding<[ProfileRoute]>
    ) -> some View {
        switch self {
        case .settings:      SettingsHomeView(prefs: prefs, auth: auth, teamAPI: teamAPI, path: path)
        case .appearance:    AppearanceScreen(prefs: prefs)
        case .recording:     RecordingSettingsScreen(prefs: prefs)
        case .notifications: NotificationsSettingsScreen(prefs: prefs)
        case .ai:            AISettingsScreen(prefs: prefs)
        case .integrations:  IntegrationsSettingsScreen(teamAPI: teamAPI)
        case .permissions:   PermissionsScreen(prefs: prefs, permissions: permissions)
        case .members:       TeamMembersScreen(members: members)
        case .billing:       ComingSoonScreen(title: "Billing")
        }
    }
}

private struct ComingSoonScreen: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: title) { dismiss() }
            VStack(spacing: 10) {
                Image(systemName: "hourglass")
                    .font(.system(size: 32))
                    .foregroundStyle(CBColors.muted)
                Text("Coming soon")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}

private struct TeamMembersScreen: View {
    let members: [TeamMember]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Team members") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Team members", subtitle: "People in your workspace.")

                    if members.isEmpty {
                        Text("No members found.")
                            .font(.system(size: 13))
                            .foregroundStyle(CBColors.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        SettingsGroup {
                            ForEach(members) { member in
                                SettingsRow(
                                    title: member.name ?? member.email,
                                    detail: member.role.capitalized,
                                    leading: {
                                        Avatar(
                                            name: member.name ?? member.email,
                                            size: 32,
                                            seed: member.email.hashValue
                                        )
                                    }
                                ) { EmptyView() }
                            }
                        }
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}
