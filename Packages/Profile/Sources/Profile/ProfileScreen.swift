import SwiftUI
import DesignSystem
import OSLog
import Auth
import Networking

private let profileLog = Logger(subsystem: "com.collabute.mobile", category: "Profile")

public struct ProfileScreen: View {
    let auth: AuthService
    let teamAPI: TeamAPI
    /// Shared with the app root. Changes here also drive the app-level
    /// `.preferredColorScheme`, `.tint`, and dynamic-type modifiers, so a
    /// theme tap in this tab instantly repaints the rest of the app.
    @Bindable var prefs: SettingsPrefs
    @State private var permissions = PermissionsService()
    @State private var members: [TeamMember] = []
    @State private var isLoadingMembers = false
    @State private var membersLoadError: String?

    public init(auth: AuthService, teamAPI: TeamAPI, prefs: SettingsPrefs) {
        self.auth = auth
        self.teamAPI = teamAPI
        self.prefs = prefs
    }

    @State private var path: [ProfileRoute] = []

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    hero
                    groups
                    footerVersion
                    Color.clear.frame(height: 120)
                }
            }
            .background(CBColors.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ProfileRoute.self) { route in
                route.view(
                    prefs: prefs,
                    permissions: permissions,
                    auth: auth,
                    teamAPI: teamAPI,
                    members: members,
                    membersLoading: isLoadingMembers,
                    membersError: membersLoadError,
                    reloadMembers: { await loadMembers() }
                )
                .onAppear { profileLog.info("destination appeared route=\(String(describing: route), privacy: .public)") }
            }
        }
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
            // Deep-link from the env var to any category. The old two-level
            // (.settings → child) push was flattened out in build 11, so we
            // just push the route directly.
            if let raw = ProcessInfo.processInfo.environment["CB_DEV_PROFILE_ROUTE"],
               let route = ProfileRoute(debugName: raw) {
                path = [route]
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
                    systemImage: "link",
                    title: "Integrations",
                    detail: "Manage connections",
                    route: .integrations
                )
                pushRow(
                    systemImage: "creditcard",
                    title: "Plan & billing",
                    detail: displayPlan ?? "View plan",
                    route: .billing
                )
            }

            SettingsGroup(label: "App") {
                pushRow(
                    systemImage: "sparkles",
                    title: "Appearance",
                    detail: prefs.theme.label,
                    route: .appearance
                )
                pushRow(
                    systemImage: "mic",
                    title: "Recording",
                    detail: recordingSummary,
                    route: .recording
                )
                pushRow(
                    systemImage: "bell",
                    title: "Notifications",
                    detail: "Meetings, mentions, tasks",
                    route: .notifications
                )
                // AI assistant row removed in build 18 — the model/tone
                // picker was surfacing model names we don't route to yet.
                // Re-add once the backend exposes a real model selector.
                pushRow(
                    systemImage: "lock.shield",
                    title: "Permissions",
                    detail: "Mic, notifications, calendar",
                    route: .permissions
                )
            }

            SettingsGroup(label: "About") {
                SettingsRow(
                    systemImage: "clock",
                    title: TimeZone.current.identifier.replacingOccurrences(of: "_", with: " "),
                    detail: "Detected from device"
                )
                SettingsRow(systemImage: "bubble.left", title: "Help center", action: {}) { SettingsChevron() }
                SettingsRow(systemImage: "envelope",    title: "Send feedback", action: {}) { SettingsChevron() }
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

    private var recordingSummary: String {
        let transcribe = prefs.autoTranscribe ? "Auto-transcribe on" : "Manual only"
        let pill = prefs.pillEnabled ? "Pill on" : "Pill off"
        return "\(transcribe) · \(pill)"
    }

    /// Tappable row. Passes the action DOWN into SettingsRow so the Button
    /// is the row's own body (same path as the working Sign Out row), rather
    /// than wrapping SettingsRow in an outer Button or onTapGesture which
    /// iOS 26 silently swallows in this layout.
    private func pushRow(
        systemImage: String,
        title: String,
        detail: String?,
        route: ProfileRoute
    ) -> some View {
        SettingsRow(
            systemImage: systemImage,
            title: title,
            detail: detail,
            action: {
                profileLog.info("tap → \(String(describing: route), privacy: .public)")
                path.append(route)
            }
        ) { SettingsChevron() }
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
            membersLoadError = nil
        } catch {
            // Capture so TeamMembersScreen can surface the reason instead of
            // silently rendering "No members found." on a network failure.
            membersLoadError = (error as? Networking.APIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - Routes

public enum ProfileRoute: Hashable {
    case appearance
    case recording
    case notifications
    case integrations
    case permissions
    case members
    case billing

    init?(debugName: String) {
        switch debugName {
        case "appearance":    self = .appearance
        case "recording":     self = .recording
        case "notifications": self = .notifications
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
        membersLoading: Bool,
        membersError: String?,
        reloadMembers: @escaping () async -> Void
    ) -> some View {
        switch self {
        case .appearance:    AppearanceScreen(prefs: prefs)
        case .recording:     RecordingSettingsScreen(prefs: prefs)
        case .notifications: NotificationsSettingsScreen(prefs: prefs)
        case .integrations:  IntegrationsSettingsScreen(teamAPI: teamAPI)
        case .permissions:   PermissionsScreen(prefs: prefs, permissions: permissions)
        case .members:
            TeamMembersScreen(
                members: members,
                isLoading: membersLoading,
                loadError: membersError,
                reload: reloadMembers
            )
        case .billing:       BillingScreen(teamAPI: teamAPI)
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
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct TeamMembersScreen: View {
    let members: [TeamMember]
    let isLoading: Bool
    let loadError: String?
    let reload: () async -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Team members") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Team members", subtitle: "People in your workspace.")

                    if isLoading && members.isEmpty {
                        ProgressView()
                            .tint(CBColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if let loadError, members.isEmpty {
                        errorState(loadError)
                    } else if members.isEmpty {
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
            .refreshable { await reload() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { if members.isEmpty { await reload() } }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(CBColors.warning)
            Text("Couldn't load team")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(CBColors.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Button { Task { await reload() } } label: {
                Text("Retry")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .background(
                        Capsule().fill(CBColors.accent.opacity(0.2))
                            .overlay(Capsule().strokeBorder(CBColors.accent.opacity(0.4), lineWidth: 0.5))
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
        .padding(.top, 40)
    }
}
