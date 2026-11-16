import DesignSystem
import Networking
import SwiftUI

/// Settings › Connectors, as on desktop: Calendars, Scheduling, Flow
/// connectors, Infrastructure, Communication, Analytics, Docs & Knowledge.
/// Desktop-only cards (Chrome extension, coding agents, Granola's local
/// import) stay on the Mac.
struct ConnectorsScreen: View {
    let teamAPI: TeamAPI
    let cacheOwner: String?
    @Environment(\.dismiss) private var dismiss

    @State private var snapshot: ConnectorsSnapshot
    @State private var hasLoaded: Bool
    @State private var loading = false
    @State private var permissions: MyPermissionsResponse?
    @State private var entitlement: BillingEntitlementResponse?
    @State private var entitlementFailed = false
    @State private var settings: [IntegrationSetting] = []
    @State private var busy: String?
    @State private var notice: SettingsNotice?
    @State private var caldavSheet: CaldavSheet?

    init(teamAPI: TeamAPI, cacheOwner: String?) {
        self.teamAPI = teamAPI
        self.cacheOwner = cacheOwner
        let cached = SettingsDataCache.load(.integrationsStatus, owner: cacheOwner, as: ConnectorsSnapshot.self)
        _snapshot = State(initialValue: cached ?? ConnectorsSnapshot())
        _hasLoaded = State(initialValue: cached != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Connectors") { dismiss() }
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Connectors", subtitle: "The apps Collabute reads from and works in for you.")
                    if let notice { SettingsNoticeBanner(notice: notice) }
                    if loading && !hasLoaded { checkingLine }

                    section("Calendars", [.google, .outlook, .icloud, .caldav].filter { $0 != .outlook || snapshot[$0].connected })
                    section(
                        "Scheduling",
                        [.calendly, .calcom].filter { snapshot[$0].connected || snapshot[$0].available },
                        footer: "Adds booking details — invitee answers, event type — to your meetings. Works with or without a connected calendar."
                    )
                    if !snapshot.mcp.isEmpty {
                        SettingsGroup(label: "Flow connectors", footer: "Apps Flow can work in for you. Each connection is personal to you.") {
                            ForEach(snapshot.mcp) { mcpRow($0) }
                        }
                        .padding(.bottom, CBSpacing.l)
                    }
                    section("Infrastructure", [.vercel, .github])
                    section("Communication", [.slack])
                    section("Analytics", [.posthog])
                    section("Docs & Knowledge", [.notion])

                    Color.clear.frame(height: 120).id("end")
                }
                .cbReadableWidth(CBLayout.formWidth)
            }
            .refreshable { await load() }
            #if DEBUG
            // CB_DEV_SCROLL=end: screenshot the bottom of the list.
            .task {
                guard ProcessInfo.processInfo.environment["CB_DEV_SCROLL"] == "end" else { return }
                try? await Task.sleep(for: .seconds(3))
                proxy.scrollTo("end", anchor: .bottom)
            }
            #endif
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        #if DEBUG
        // CB_DEV_CALDAV=1 opens the CalDAV sheet.
        .onAppear {
            if ProcessInfo.processInfo.environment["CB_DEV_CALDAV"] == "1" { caldavSheet = CaldavSheet(kind: .caldav) }
        }
        #endif
        .sheet(item: $caldavSheet) { sheet in
            CaldavSheetView(
                sheet: sheet,
                teamAPI: teamAPI,
                accounts: snapshot.caldavAccounts.filter { sheet.isICloud == $0.isICloud }
            ) { message in
                Task {
                    await load()
                    if let message { presentNotice(title: message, message: sheet.title, kind: .success, binding: $notice) }
                }
            }
            .presentationDetents([.large])
        }
    }

    private var checkingLine: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(CBColors.muted)
            Text("Checking connections")
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.muted)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    // MARK: - Sections

    @ViewBuilder
    private func section(_ title: String, _ connectors: [Connector], footer: String? = nil) -> some View {
        if !connectors.isEmpty {
            SettingsGroup(label: title, footer: footer) {
                ForEach(connectors, id: \.self) { connector in
                    row(connector)
                    if snapshot[connector].connected, connector.accessSettingType != nil, canConfigure {
                        accessRows(connector)
                    }
                }
            }
            .padding(.bottom, CBSpacing.l)
        }
    }

    private func row(_ connector: Connector) -> some View {
        let state = snapshot[connector]
        let detail = state.connected ? (state.needsReauth ? "Needs reconnecting" : (state.label ?? "Connected")) : connector.blurb
        return SettingsRow(
            title: connector.name,
            detail: detail,
            action: rowAction(connector),
            leading: { ConnectorLogo(asset: connector.logo) },
            trailing: { trailing(connector) }
        )
    }

    private func rowAction(_ connector: Connector) -> (() -> Void)? {
        if connector.isCaldav, snapshot[connector].connected {
            return { caldavSheet = CaldavSheet(kind: connector) }
        }
        if !snapshot[connector].connected, disabledReason(connector) == nil {
            return { connect(connector) }
        }
        return nil
    }

    @ViewBuilder
    private func trailing(_ connector: Connector) -> some View {
        let state = snapshot[connector]
        if state.connected && state.needsReauth && canDisconnect(connector) {
            PillActionButton("Reconnect", busy: busy == connector.rawValue) { connect(connector) }
        } else if state.connected {
            HStack(spacing: 8) {
                Chip("Connected", tint: .success, systemImage: "checkmark")
                if connector.isCaldav {
                    Image(systemName: "chevron.right")
                        .font(.cb(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.muted)
                } else if canDisconnect(connector) {
                    DisconnectButton(label: connector.name, busy: busy == connector.rawValue) { disconnect(connector) }
                }
            }
        } else if let reason = disabledReason(connector) {
            Chip(reason, tint: .muted)
        } else {
            PillActionButton("Connect", busy: busy == connector.rawValue) { connect(connector) }
        }
    }

    private func mcpRow(_ connector: McpConnector) -> some View {
        let key = "mcp:\(connector.provider)"
        let detail: String
        if connector.needsReauth {
            detail = "Needs reconnecting"
        } else if connector.connected {
            detail = connector.accountLabel.map { "Connected as \($0)" } ?? "Connected"
        } else {
            detail = "Let Flow work in \(connector.displayName) for you"
        }
        return SettingsRow(
            title: connector.displayName,
            detail: detail,
            action: !connector.connected && connector.available ? { connectMcp(connector) } : nil,
            leading: { ConnectorLogo(asset: mcpLogo(connector.provider), systemImage: "puzzlepiece.extension") },
            trailing: {
                if connector.needsReauth {
                    PillActionButton("Reconnect", busy: busy == key) { connectMcp(connector) }
                } else if connector.connected {
                    HStack(spacing: 8) {
                        Chip("Connected", tint: .success, systemImage: "checkmark")
                        DisconnectButton(label: connector.displayName, busy: busy == key) { disconnectMcp(connector) }
                    }
                } else if !connector.available {
                    Chip("Not available yet", tint: .muted)
                } else {
                    PillActionButton("Connect", busy: busy == key) { connectMcp(connector) }
                }
            }
        )
    }

    private func mcpLogo(_ provider: String) -> String? {
        switch provider {
        case "linear": return "LinearLogo"
        case "slack": return "SlackLogo"
        case "notion": return "NotionLogo"
        case "github": return "GitHubLogo"
        default: return nil
        }
    }

    // MARK: - Who can use (admins, workspace connectors)

    @ViewBuilder
    private func accessRows(_ connector: Connector) -> some View {
        let roles = allowedRoles(connector)
        HStack(spacing: 8) {
            Text("Who can use")
                .font(.cb(size: 12, weight: .medium))
                .foregroundStyle(CBColors.muted)
            Spacer()
            ForEach(["member", "admin", "owner"], id: \.self) { role in
                let on = roles.contains(role)
                Button { toggle(role, for: connector) } label: {
                    Text(role.capitalized)
                        .font(.cb(size: 12, weight: .semibold))
                        .foregroundStyle(on ? CBColors.bg : CBColors.fgSoft)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(on ? CBColors.fg : CBColors.fg.opacity(0.06), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.cbPress(scale: 0.94, pressedOpacity: 0.85))
                .disabled(busy != nil)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private func allowedRoles(_ connector: Connector) -> [String] {
        settings.first(where: { $0.integrationType == connector.accessSettingType })?.allowedRoles ?? ["member", "admin", "owner"]
    }

    private func toggle(_ role: String, for connector: Connector) {
        guard let type = connector.accessSettingType, busy == nil else { return }
        var roles = allowedRoles(connector)
        if roles.contains(role) { roles.removeAll { $0 == role } } else { roles.append(role) }
        busy = "access:\(type)"
        Task {
            defer { busy = nil }
            do {
                let updated = try await teamAPI.updateIntegrationSettings(type: type, allowedRoles: roles)
                settings.removeAll { $0.integrationType == type }
                settings.append(updated)
            } catch {
                presentNotice(title: "Couldn't update access", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    // MARK: - Gates (desktop's tile status rules)

    private var role: String? { permissions?.role }
    private var isAdmin: Bool { role == "admin" || role == "owner" }
    private var canConfigure: Bool { permissions?.permissions.contains("integration:configure") ?? isAdmin }

    private func canDisconnect(_ connector: Connector) -> Bool {
        connector.isOrgWide ? isAdmin : true
    }

    private func disabledReason(_ connector: Connector) -> String? {
        if connector.isPremium {
            if entitlementFailed { return "Unavailable" }
            if entitlement?.gates.canUsePremiumIntegrations == false { return "Not on your plan" }
        }
        if connector.isOrgWide, permissions != nil, !isAdmin { return "Admin connects" }
        return nil
    }

    // MARK: - Actions

    private func connect(_ connector: Connector) {
        if connector.isCaldav {
            caldavSheet = CaldavSheet(kind: connector)
            return
        }
        guard busy == nil else { return }
        busy = connector.rawValue
        Task {
            defer { busy = nil }
            do {
                let url = try await teamAPI.connectURL(for: connector)
                let callback = ConnectorCallback(try await presentWebAuth(url: url))
                if case .failed(let code) = callback {
                    presentNotice(title: "\(connector.name) not connected", message: ConnectorCallback.message(for: code), kind: .warning, binding: $notice)
                    return
                }
                await load()
                presentNotice(title: "Connected", message: connector.name, kind: .success, binding: $notice)
            } catch is CancellationError {
                // Closed the sign-in sheet.
            } catch {
                presentNotice(title: "\(connector.name) not connected", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func connectMcp(_ connector: McpConnector) {
        guard busy == nil else { return }
        busy = "mcp:\(connector.provider)"
        Task {
            defer { busy = nil }
            do {
                let url = try await teamAPI.mcpConnectURL(provider: connector.provider)
                switch ConnectorCallback(try await presentWebAuth(url: url)) {
                case .pending(let claim):
                    _ = try await teamAPI.claimMcp(provider: connector.provider, claim: claim)
                case .success:
                    break
                case .failed(let code):
                    presentNotice(title: "\(connector.displayName) not connected", message: ConnectorCallback.message(for: code), kind: .warning, binding: $notice)
                    return
                }
                await load()
                presentNotice(title: "Connected", message: connector.displayName, kind: .success, binding: $notice)
            } catch is CancellationError {
            } catch {
                presentNotice(title: "\(connector.displayName) not connected", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func disconnect(_ connector: Connector) {
        guard busy == nil else { return }
        busy = connector.rawValue
        Task {
            defer { busy = nil }
            do {
                try await teamAPI.disconnect(connector)
                snapshot.states[connector] = .off
                await load()
            } catch {
                presentNotice(title: "Couldn't disconnect", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func disconnectMcp(_ connector: McpConnector) {
        guard busy == nil else { return }
        busy = "mcp:\(connector.provider)"
        Task {
            defer { busy = nil }
            do {
                try await teamAPI.disconnectMcp(provider: connector.provider)
                await load()
            } catch {
                presentNotice(title: "Couldn't disconnect", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false; hasLoaded = true }
        async let loaded = teamAPI.connectorsSnapshot()
        async let perms = try? teamAPI.myPermissions()
        async let ent = try? teamAPI.billingEntitlement()
        async let set = try? teamAPI.listIntegrationSettings()
        let next = await loaded
        snapshot = next
        SettingsDataCache.save(next, for: .integrationsStatus, owner: cacheOwner)
        permissions = await perms
        let entitlementResult = await ent
        entitlement = entitlementResult
        entitlementFailed = entitlementResult == nil
        settings = await set ?? settings
    }
}

// MARK: - Pieces

private struct ConnectorLogo: View {
    let asset: String?
    var systemImage = "link"

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
            if let asset {
                Image(asset).resizable().scaledToFit().padding(6)
            } else {
                Image(systemName: systemImage)
                    .font(.cb(size: 14))
                    .foregroundStyle(Color.black.opacity(0.7))
            }
        }
        .frame(width: 32, height: 32)
    }
}

private struct DisconnectButton: View {
    let label: String
    let busy: Bool
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button { confirming = true } label: {
            ZStack {
                Circle().fill(CBColors.fg.opacity(0.06))
                if busy {
                    ProgressView().controlSize(.small).tint(CBColors.muted)
                } else {
                    Image(systemName: "xmark")
                        .font(.cb(size: 11, weight: .bold))
                        .foregroundStyle(CBColors.mutedStrong)
                }
            }
            .frame(width: 28, height: 28)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .disabled(busy)
        .accessibilityLabel("Disconnect \(label)")
        .confirmationDialog("Disconnect \(label)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive, action: action)
        }
    }
}

// MARK: - CalDAV (iCloud and other calendars connect with a password)

struct CaldavSheet: Identifiable {
    let kind: Connector
    var id: String { kind.rawValue }
    var isICloud: Bool { kind == .icloud }
    var title: String { kind.name }
}

private struct CaldavSheetView: View {
    let sheet: CaldavSheet
    let teamAPI: TeamAPI
    let accounts: [CaldavAccount]
    let onChange: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var preset: CaldavPreset = .fastmail
    @State private var username = ""
    @State private var password = ""
    @State private var serverURL = ""
    @State private var working = false
    @State private var error: String?
    @State private var removing: String?
    @State private var confirmRemove: CaldavAccount?
    @State private var reauthAccount: CaldavAccount?
    @State private var reauthPassword = ""

    var body: some View {
        NavigationStack {
            Form {
                if !accounts.isEmpty {
                    Section("Connected") {
                        ForEach(accounts) { account in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.email ?? account.username)
                                        .font(.cb(size: 15, weight: .medium))
                                    Text(account.needsReauth ? "Needs your password again" : (account.displayName ?? CaldavPreset(rawValue: account.preset)?.label ?? account.preset))
                                        .font(.cb(size: 12))
                                        .foregroundStyle(account.needsReauth ? CBColors.warning : CBColors.muted)
                                }
                                Spacer()
                                if account.needsReauth {
                                    Button("Fix") { reauthPassword = ""; reauthAccount = account }
                                }
                                if removing == account.id {
                                    ProgressView()
                                } else {
                                    Button(role: .destructive) { confirmRemove = account } label: { Image(systemName: "trash") }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Remove \(account.email ?? account.username)")
                                }
                            }
                        }
                    }
                    .confirmationDialog(
                        "Remove this calendar account?",
                        isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                        titleVisibility: .visible,
                        presenting: confirmRemove
                    ) { account in
                        Button("Remove", role: .destructive) { remove(account) }
                    } message: { _ in
                        Text("Its meetings stop showing in Collabute until you connect it again.")
                    }
                }

                Section {
                    if !sheet.isICloud {
                        Picker("Provider", selection: $preset) {
                            ForEach(CaldavPreset.allCases.filter { $0 != .icloud }) { Text($0.label).tag($0) }
                        }
                    }
                    TextField(sheet.isICloud ? "Apple Account email" : "Username or email", text: $username)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(sheet.isICloud ? "App-specific password" : "Password or app password", text: $password)
                        .textContentType(.password)
                    if !sheet.isICloud && preset.needsServerURL {
                        TextField("Server address (https://…)", text: $serverURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text(accounts.isEmpty ? "Connect" : "Add another")
                } footer: {
                    if sheet.isICloud {
                        Text("iCloud needs an app-specific password, not your Apple Account password. Make one at account.apple.com › Sign-In and Security › App-Specific Passwords.")
                    } else {
                        Text("Many providers want an app password here rather than your normal one.")
                    }
                }

                if let error {
                    Section { Text(error).foregroundStyle(CBColors.warning).font(.cb(size: 13)) }
                }

                Section {
                    Button {
                        add()
                    } label: {
                        HStack {
                            Text(working ? "Connecting…" : "Connect")
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!canSubmit || working)
                }
            }
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
            .alert("Password for \(reauthAccount?.email ?? reauthAccount?.username ?? "")", isPresented: Binding(
                get: { reauthAccount != nil }, set: { if !$0 { reauthAccount = nil } }
            )) {
                SecureField("Password", text: $reauthPassword)
                Button("Cancel", role: .cancel) {}
                Button("Save") { if let reauthAccount { reauth(reauthAccount) } }
            }
        }
        .onAppear { if sheet.isICloud { preset = .icloud } }
    }

    private var canSubmit: Bool {
        !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
            && (sheet.isICloud || !preset.needsServerURL || serverURL.hasPrefix("https://"))
    }

    private func add() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                _ = try await teamAPI.addCaldavAccount(
                    preset: sheet.isICloud ? .icloud : preset,
                    username: username.trimmingCharacters(in: .whitespaces),
                    password: password,
                    serverURL: !sheet.isICloud && preset.needsServerURL ? serverURL : nil
                )
                onChange("Connected")
                dismiss()
            } catch {
                self.error = caldavMessage(error)
            }
        }
    }

    private func remove(_ account: CaldavAccount) {
        removing = account.id
        Task {
            defer { removing = nil }
            do {
                try await teamAPI.removeCaldavAccount(id: account.id)
                onChange("Removed")
                if accounts.count <= 1 { dismiss() }
            } catch {
                self.error = caldavMessage(error)
            }
        }
    }

    private func reauth(_ account: CaldavAccount) {
        let password = reauthPassword
        Task {
            do {
                _ = try await teamAPI.reauthCaldavAccount(id: account.id, password: password)
                onChange("Reconnected")
            } catch {
                self.error = caldavMessage(error)
            }
        }
    }

    /// The gateway answers `{error: {code, message}}`; show its message.
    private func caldavMessage(_ error: Error) -> String {
        if case APIError.server(_, let message) = error,
           let data = message.data(using: .utf8),
           let body = try? JSONDecoder().decode(CaldavErrorBody.self, from: data),
           let text = body.error?.message ?? body.message?.error?.message {
            return text
        }
        return userFacingMessage(for: error)
    }

    private struct CaldavErrorBody: Decodable {
        struct Inner: Decodable { let code: String?; let message: String? }
        struct Wrapped: Decodable { let error: Inner? }
        let error: Inner?
        let message: Wrapped?
    }
}
