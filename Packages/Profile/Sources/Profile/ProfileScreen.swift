import SwiftUI
import DesignSystem
import OSLog
import Auth
import Networking

private let profileLog = Logger(subsystem: "com.collabute.mobile", category: "Profile")

public struct ProfileScreen: View {
    let auth: AuthService
    let teamAPI: TeamAPI
    let onSignOut: @MainActor () async -> Void
    /// Deletes the account on the server, then ends the session on this
    /// device without any further authenticated calls.
    let onDeleteAccount: @MainActor () async throws -> Void
    /// Shared with the app root. Changes here also drive the app-level
    /// `.preferredColorScheme`, `.tint`, and dynamic-type modifiers, so a
    /// theme tap in this tab instantly repaints the rest of the app.
    @Bindable var prefs: SettingsPrefs
    @State private var permissions = PermissionsService()
    @State private var members: [TeamMember] = []
    @State private var membersCacheIsFresh = false
    @State private var isLoadingMembers = false
    @State private var membersLoadError: String?
    @State private var showSignOutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var isDeletingAccount = false
    @State private var deleteAccountError: String?
    @Environment(\.openURL) private var openURL

    public init(
        auth: AuthService,
        teamAPI: TeamAPI,
        prefs: SettingsPrefs,
        onSignOut: @escaping @MainActor () async -> Void,
        onDeleteAccount: @escaping @MainActor () async throws -> Void
    ) {
        self.auth = auth
        self.teamAPI = teamAPI
        self.prefs = prefs
        self.onSignOut = onSignOut
        self.onDeleteAccount = onDeleteAccount
        let owner = Self.cacheOwner(for: auth.state)
        let cachedMembers = SettingsDataCache.load(.teamMembers, owner: owner, as: [TeamMember].self) ?? []
        _members = State(initialValue: cachedMembers)
        _membersCacheIsFresh = State(
            initialValue: SettingsDataCache.loadFresh(.teamMembers, owner: owner, as: [TeamMember].self) != nil
        )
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
                .cbReadableWidth(CBLayout.formWidth)
            }
            .background(CBColors.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ProfileRoute.self) { route in
                route.view(
                    prefs: prefs,
                    permissions: permissions,
                    auth: auth,
                    teamAPI: teamAPI,
                    cacheOwner: cacheOwner,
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
            if !membersCacheIsFresh {
                Task { await loadMembers() }
            }
        }
        .onChange(of: cacheOwner) { _, _ in
            resetMembersFromScopedCache()
            if !membersCacheIsFresh {
                Task { await loadMembers() }
            }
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
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Spacer()
            // Right-side action slot kept symmetrical for layout. The edit
            // pencil that lived here was a "Coming soon" stub; rather than
            // ship a tappable no-op we leave the slot empty until profile
            // editing is wired up to the backend.
            Spacer().frame(width: 38, height: 38)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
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
        currentUser?.plan.map { displayTierLabel($0) }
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
                    .font(.cb(size: 28, weight: .bold))
                    .foregroundStyle(CBColors.fg)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.cb(size: 22, weight: .bold))
                    .foregroundStyle(CBColors.fg)
                Text(displayEmail)
                    .font(.cb(size: 13))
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
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 24)
    }

    private var groups: some View {
        VStack(spacing: 0) {
            SettingsGroup(label: "Workspace") {
                pushRow(
                    systemImage: "person.2",
                    title: "Team members",
                    detail: workspaceDetail,
                    route: .members
                )
                pushRow(
                    systemImage: "link",
                    title: "Connectors",
                    detail: "Calendars, Slack, Linear and more",
                    route: .integrations
                )
                pushRow(
                    systemImage: "creditcard",
                    title: "Plan",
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
                    systemImage: "bell",
                    title: "Notifications",
                    detail: "Reminders, delivery, quiet hours",
                    route: .notifications
                )
                pushRow(
                    systemImage: "lock.shield",
                    title: "Permissions",
                    detail: "Microphone, notifications",
                    route: .permissions
                )
            }

            SettingsGroup(label: "About") {
                if let orgName = currentUser?.organizationName {
                    SettingsRow(
                        systemImage: "folder",
                        title: orgName,
                        detail: "Workspace"
                    )
                }
                SettingsRow(
                    systemImage: "clock",
                    title: TimeZone.current.identifier.replacingOccurrences(of: "_", with: " "),
                    detail: "Detected from device"
                )
                linkRow(systemImage: "questionmark.circle", title: "Help & support", url: Self.supportURL)
                linkRow(systemImage: "hand.raised", title: "Privacy Policy", url: Self.privacyURL)
                linkRow(systemImage: "doc.text", title: "Terms and Conditions", url: Self.termsURL)
            }

            SettingsGroup {
                SettingsRow(
                    systemImage: "xmark.circle",
                    title: "Sign out",
                    danger: true,
                    action: {
                        profileLog.info("tap → signOut prompt")
                        showSignOutConfirm = true
                    }
                ) { EmptyView() }
            }
            .confirmationDialog(
                "Sign out of Collabute?",
                isPresented: $showSignOutConfirm,
                titleVisibility: .visible
            ) {
                Button("Sign out", role: .destructive) {
                    profileLog.info("tap → signOut confirmed")
                    Task { await onSignOut() }
                }
                Button("Cancel", role: .cancel) {}
            }

            SettingsGroup(footer: "Permanently deletes your account, meetings, transcripts and connected apps. Workspaces where you're the only member are deleted too.") {
                SettingsRow(
                    systemImage: "trash",
                    title: isDeletingAccount ? "Deleting account…" : "Delete account",
                    danger: true,
                    action: {
                        guard !isDeletingAccount else { return }
                        profileLog.info("tap → deleteAccount prompt")
                        showDeleteConfirm = true
                    },
                    trailing: {
                        if isDeletingAccount { ProgressView() }
                    }
                )
            }
            .alert("Delete your account?", isPresented: $showDeleteConfirm) {
                Button("Delete account", role: .destructive) {
                    profileLog.info("tap → deleteAccount confirmed")
                    Task { await deleteAccount() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your account, meetings, transcripts and connected apps will be permanently deleted. This can't be undone.")
            }
            .alert(
                "Couldn't delete your account",
                isPresented: Binding(get: { deleteAccountError != nil }, set: { if !$0 { deleteAccountError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteAccountError ?? "")
            }
        }
    }

    private func deleteAccount() async {
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        do {
            try await onDeleteAccount()
        } catch {
            profileLog.error("deleteAccount failed: \(String(describing: error), privacy: .public)")
            deleteAccountError = "Something went wrong. Please try again, or contact support@collabute.ai."
        }
    }

    private var workspaceDetail: String {
        if isLoadingMembers && members.isEmpty { return "Loading…" }
        if let err = membersLoadError, members.isEmpty { return err }
        return "\(members.count) member\(members.count == 1 ? "" : "s")"
    }

    private var cacheOwner: String? {
        Self.cacheOwner(for: auth.state)
    }

    /// One person in one workspace: connector status is per person, so a
    /// teammate signing in on the same phone never sees someone else's.
    static func cacheOwner(for state: AuthState) -> String? {
        switch state {
        case .signedIn(let user), .sessionExpired(let user):
            return "\(user.organizationId ?? "personal")/\(user.id)"
        case .signedOut, .signingIn, .restoring:
            return nil
        }
    }

    static let supportURL = URL(string: "https://collabute.ai/support")!
    static let privacyURL = URL(string: "https://collabute.ai/privacy-policy")!
    static let termsURL = URL(string: "https://collabute.ai/terms-and-conditions")!

    private func linkRow(systemImage: String, title: String, url: URL) -> some View {
        SettingsRow(
            systemImage: systemImage,
            title: title,
            action: { openURL(url) },
            trailing: {
                Image(systemName: "arrow.up.right")
                    .font(.cb(size: 12, weight: .semibold))
                    .foregroundStyle(CBColors.muted)
                    .accessibilityHidden(true)
            }
        )
        .accessibilityAddTraits(.isLink)
        .accessibilityHint("Opens in your browser")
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
            .font(.cb(size: 11))
            .foregroundStyle(CBColors.muted)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 20)
    }

    private func loadMembers() async {
        guard let cacheOwner else {
            members = []
            membersCacheIsFresh = false
            return
        }
        guard !isLoadingMembers else { return }
        isLoadingMembers = true
        defer { isLoadingMembers = false }
        do {
            let loaded = try await teamAPI.listMembers()
            members = loaded
            SettingsDataCache.save(loaded, for: .teamMembers, owner: cacheOwner)
            membersCacheIsFresh = true
            membersLoadError = nil
        } catch {
            // Capture so TeamMembersScreen can surface the reason instead of
            // silently rendering "No members found." on a network failure.
            membersLoadError = UserFacingError.message(for: error)
        }
    }

    private func resetMembersFromScopedCache() {
        let owner = cacheOwner
        members = SettingsDataCache.load(.teamMembers, owner: owner, as: [TeamMember].self) ?? []
        membersCacheIsFresh = SettingsDataCache.loadFresh(.teamMembers, owner: owner, as: [TeamMember].self) != nil
        membersLoadError = nil
    }
}

// MARK: - Routes

public enum ProfileRoute: Hashable {
    case appearance
    case notifications
    case integrations
    case permissions
    case members
    case billing

    init?(debugName: String) {
        switch debugName {
        case "appearance":    self = .appearance
        case "notifications": self = .notifications
        case "integrations":  self = .integrations
        case "permissions":   self = .permissions
        case "members":       self = .members
        case "billing":       self = .billing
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
        cacheOwner: String?,
        members: [TeamMember],
        membersLoading: Bool,
        membersError: String?,
        reloadMembers: @escaping () async -> Void
    ) -> some View {
        switch self {
        case .appearance:    AppearanceScreen(prefs: prefs)
        case .notifications: NotificationsSettingsScreen(prefs: prefs, permissions: permissions, teamAPI: teamAPI)
        case .integrations:  ConnectorsScreen(teamAPI: teamAPI, cacheOwner: cacheOwner)
        case .permissions:   PermissionsScreen(permissions: permissions)
        case .members:
            TeamMembersScreen(
                members: members,
                isLoading: membersLoading,
                loadError: membersError,
                reload: reloadMembers
            )
        case .billing:
            BillingScreen(teamAPI: teamAPI, initialTier: currentBillingTier(from: auth), cacheOwner: cacheOwner)
        }
    }

    @MainActor
    private func currentBillingTier(from auth: AuthService) -> String? {
        switch auth.state {
        case .signedIn(let user), .sessionExpired(let user):
            return user.plan
        default:
            return nil
        }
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
                        SettingsErrorCard(
                            title: "Couldn't load team",
                            message: loadError,
                            retry: { Task { await reload() } }
                        )
                    } else if members.isEmpty {
                        Text("No members found.")
                            .font(.cb(size: 13))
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
                                            seed: stableSeed(member.email)
                                        )
                                    }
                                ) { EmptyView() }
                            }
                        }
                    }

                    Color.clear.frame(height: 120)
                }
                .cbReadableWidth(CBLayout.formWidth)
            }
            .refreshable { await reload() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { if members.isEmpty { await reload() } }
    }
}

/// Deterministic across launches (unlike `String.hashValue`). FNV-1a over
/// UTF-8 bytes; we only need a stable bucket index, not cryptographic strength.
private func stableSeed(_ s: String) -> Int {
    var h: UInt64 = 0xcbf29ce484222325
    for byte in s.utf8 {
        h ^= UInt64(byte)
        h &*= 0x100000001b3
    }
    return Int(truncatingIfNeeded: h)
}
