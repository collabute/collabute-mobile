import SwiftUI
import DesignSystem
import Auth
import Networking

// SettingsHomeView used to be a nested landing page between Profile and the
// individual category screens (Appearance, Recording, Notifications, AI,
// Integrations, Team, Billing). It duplicated Profile's own rows, so build 11
// flattened the hierarchy — Profile now links directly to each category and
// SettingsHomeView is gone. Category screens below stay unchanged.

// MARK: - Appearance

struct AppearanceScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Environment(\.dismiss) private var dismiss

    private let accentSwatches: [String] = ["217CE5", "8B5CF6", "10B981", "F97316", "EC4899", "EAB308"]

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Appearance") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Appearance", subtitle: "How Collabute looks on this device.")
                    themeSwatches
                    SettingsGroup(label: "Text") {
                        SettingsToggleRow(title: "Dynamic type", detail: "Follow iOS text size", isOn: $prefs.dynamicType)
                        SettingsToggleRow(title: "Increase contrast", isOn: $prefs.increaseContrast)
                    }
                    accentGroup
                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var themeSwatches: some View {
        HStack(spacing: 10) {
            ForEach(AppTheme.allCases, id: \.self) { mode in
                Button {
                    prefs.theme = mode
                } label: {
                    themeCard(mode)
                }
                .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 22)
    }

    private func themeCard(_ mode: AppTheme) -> some View {
        let active = prefs.theme == mode
        return VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(swatchGradient(mode))
                .frame(height: 68)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                )
                .overlay(alignment: .top) {
                    VStack(spacing: 4) {
                        Capsule().fill(Color.white.opacity(0.4)).frame(height: 6).padding(.horizontal, 8)
                        Capsule().fill(Color.white.opacity(0.2)).frame(height: 4).padding(.horizontal, 20)
                    }.padding(.top, 8)
                }
                .padding(8)
            Text(mode.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text(mode.description)
                .font(.system(size: 10))
                .foregroundStyle(CBColors.muted)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(active ? CBColors.accent.opacity(0.1) : Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(active ? CBColors.accent : CBColors.hair, lineWidth: active ? 1.5 : 0.5)
                )
        )
    }

    private func swatchGradient(_ mode: AppTheme) -> LinearGradient {
        switch mode {
        case .light:  return LinearGradient(colors: [Color(white: 0.98), Color(white: 0.9)], startPoint: .top, endPoint: .bottom)
        case .dark:   return LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
        case .system: return LinearGradient(colors: [Color(white: 0.98), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
        }
    }

    private var accentGroup: some View {
        SettingsGroup(label: "Accent") {
            HStack(spacing: 10) {
                ForEach(accentSwatches, id: \.self) { hex in
                    let selected = hex == prefs.accentHex
                    Button { prefs.accentHex = hex } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0x217CE5))
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle().strokeBorder(.white, lineWidth: selected ? 2 : 0)
                            )
                            .shadow(
                                color: selected ? Color(hex: UInt32(hex, radix: 16) ?? 0x217CE5).opacity(0.6) : .clear,
                                radius: 6
                            )
                    }
                    .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Recording

struct RecordingSettingsScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Recording") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Recording", subtitle: "Capture, transcribe and review how you prefer.")

                    SettingsGroup(
                        label: "Capture",
                        footer: "Live transcription uses on-device processing when possible. Audio is deleted after 30 days."
                    ) {
                        toggleRow(icon: "mic", title: "Auto-transcribe", detail: "Generate transcript in real time", binding: $prefs.autoTranscribe)
                        toggleRow(icon: "person.wave.2", title: "Speaker diarization", detail: "Separate voices by speaker", binding: $prefs.diarize)
                        toggleRow(icon: "waveform", title: "High-quality audio", detail: "48 kHz · larger files", binding: $prefs.hiFi)
                    }

                    SettingsGroup(label: "Overlay") {
                        toggleRow(icon: "play.circle", title: "Floating pill", detail: "Draggable indicator during meetings", binding: $prefs.pillEnabled)
                    }

                    SettingsGroup(label: "AI follow-ups") {
                        toggleRow(title: "Auto-summary", detail: "Generate summary when meeting ends", binding: $prefs.autoSummary)
                        toggleRow(title: "Extract action items", binding: $prefs.extractActions)
                        toggleRow(title: "Push to Linear/Jira", detail: "When tasks are extracted", binding: $prefs.pushTasks)
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - Notifications

struct NotificationsSettingsScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Notifications") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Notifications", subtitle: nil)

                    SettingsGroup(label: "Meetings") {
                        toggleRow(title: "Upcoming meeting", detail: "10 min before each event", binding: $prefs.notifUpcoming)
                        toggleRow(title: "Auto-join prompt", detail: "Ask before recording", binding: $prefs.notifAutojoin)
                        toggleRow(title: "Summary ready", detail: "When AI finishes processing", binding: $prefs.notifSummary)
                    }

                    SettingsGroup(label: "Tasks & mentions") {
                        toggleRow(title: "Mentioned in a doc", binding: $prefs.notifMention)
                        toggleRow(title: "Task assigned to me", binding: $prefs.notifAssigned)
                        toggleRow(title: "Task due today", binding: $prefs.notifDue)
                    }

                    SettingsGroup(
                        label: "Quiet hours",
                        footer: "No sound or vibration during these times. Urgent mentions still come through."
                    ) {
                        toggleRow(title: "Enabled", binding: $prefs.quietEnabled)
                        QuietHoursTimeRow(title: "From", minutes: $prefs.quietStartMinutes)
                        QuietHoursTimeRow(title: "To",   minutes: $prefs.quietEndMinutes)
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// A settings row that shows a label + current time, and expands a compact
/// DatePicker beneath on tap. Minutes-since-midnight lets us persist to
/// UserDefaults as an Int without Date-encoding rules around time zones.
private struct QuietHoursTimeRow: View {
    let title: String
    @Binding var minutes: Int
    @State private var expanded = false

    private var displayString: String {
        let h = minutes / 60, m = minutes % 60
        let hour12 = h == 0 ? 12 : (h > 12 ? h - 12 : h)
        let ampm = h < 12 ? "AM" : "PM"
        return String(format: "%d:%02d %@", hour12, m, ampm)
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: {
                var comps = DateComponents()
                comps.hour = minutes / 60
                comps.minute = minutes % 60
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(
                title: title,
                detail: displayString,
                action: { withAnimation(CBMotion.fast) { expanded.toggle() } }
            ) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CBColors.muted)
            }
            if expanded {
                DatePicker("", selection: dateBinding, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - AI (removed build 18 — model picker was surfacing Sonnet/Opus/Haiku
// variants we don't actually route to. Reintroduce once the backend exposes
// a real model selector. See earlier commit for the previous implementation.)

// MARK: - Integrations

/// Provider rendered on the Integrations screen. Mirrors desktop's
/// `IntegrationsStatusSnapshot` keys (google, linear, jira, slack, vercel).
private enum IntegrationProvider: String, CaseIterable {
    case google, linear, jira, slack, vercel

    var label: String {
        switch self {
        case .google: return "Google Calendar"
        case .linear: return "Linear"
        case .jira:   return "Jira"
        case .slack:  return "Slack"
        case .vercel: return "Vercel"
        }
    }

    var assetName: String {
        switch self {
        case .google: return "GoogleCalendarLogo"
        case .linear: return "LinearLogo"
        case .jira:   return "JiraLogo"
        case .slack:  return "SlackLogo"
        case .vercel: return "VercelLogo"
        }
    }

    var color: Color {
        switch self {
        case .google: return Color(hex: 0x4285F4)
        case .linear: return Color(hex: 0x5E6AD2)
        case .jira:   return Color(hex: 0x2684FF)
        case .slack:  return Color(hex: 0xE01E5A)
        case .vercel: return Color.white
        }
    }
}

struct IntegrationsSettingsScreen: View {
    let teamAPI: TeamAPI
    let cacheOwner: String?
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: IntegrationsStatusSnapshot = .allDisconnected
    @State private var settings: [IntegrationSetting] = []
    @State private var permissions: MyPermissionsResponse?
    @State private var entitlement: BillingEntitlementResponse?
    @State private var linearTeams: [LinearTeam] = []
    @State private var jiraProjects: [JiraProject] = []
    @State private var slackChannels: [SlackChannel] = []
    @State private var slackMonitors: [SlackChannelMonitor] = []
    @State private var hasLoadedOnce = false
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var connectingProvider: IntegrationProvider?
    @State private var disconnectingProvider: IntegrationProvider?
    @State private var configuringProvider: IntegrationProvider?
    @State private var selectedSlackChannelId = ""
    @State private var notice: SettingsNotice?

    init(teamAPI: TeamAPI, cacheOwner: String?) {
        self.teamAPI = teamAPI
        self.cacheOwner = cacheOwner
        let cached = SettingsDataCache.load(.integrationsStatus, owner: cacheOwner, as: IntegrationsStatusSnapshot.self)
        _snapshot = State(initialValue: cached ?? .allDisconnected)
        _hasLoadedOnce = State(initialValue: cached != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Integrations") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Integrations", subtitle: "Where action items and context flow to, from your meetings.")
                    if let notice {
                        SettingsNoticeBanner(notice: notice)
                    }

                    ForEach(IntegrationProvider.allCases, id: \.self) { provider in
                        providerSection(provider)
                    }
                    if isLoading || (!hasLoadedOnce && loadError == nil) {
                        refreshStatusLine
                    }
                    if let loadError {
                        Text(loadError)
                            .font(.system(size: 12))
                            .foregroundStyle(CBColors.warning)
                            .padding(.horizontal, 22)
                            .padding(.top, 8)
                    }

                    Color.clear.frame(height: 120)
                }
            }
            .refreshable { await loadAll() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadAll() }
    }

    // MARK: - Sections

    private var refreshStatusLine: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(CBColors.muted)
            Text(hasLoadedOnce ? "Refreshing connection status" : "Checking connection status")
                .font(.system(size: 12))
                .foregroundStyle(CBColors.muted)
        }
        .padding(.horizontal, 22)
        .padding(.top, 10)
    }

    private func providerSection(_ provider: IntegrationProvider) -> some View {
        SettingsGroup(label: provider.label) {
            providerRow(
                provider,
                detail: providerDetail(for: provider),
                action: primaryAction(for: provider)
            ) {
                primaryTrailing(for: provider)
            }

            if isConnected(provider) {
                if provider != .google {
                    accessRows(for: provider)
                }
                configurationRows(for: provider)
            }
        }
    }

    // MARK: - Row

    private func providerRow<T: View>(
        _ provider: IntegrationProvider,
        detail: String,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> T
    ) -> some View {
        SettingsRow(
            title: provider.label,
            detail: detail,
            action: action,
            leading: {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(Color.white.opacity(0.85), lineWidth: 0.5)
                        )
                    Image(provider.assetName)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                }
                .frame(width: 32, height: 32)
            },
            trailing: trailing
        )
    }

    // MARK: - Snapshot helpers

    private func isConnected(_ provider: IntegrationProvider) -> Bool {
        switch provider {
        case .google: return snapshot.google.connected
        case .linear: return snapshot.linear.connected
        case .jira:   return snapshot.jira.connected
        case .slack:  return snapshot.slack.connected
        case .vercel: return snapshot.vercel.connected
        }
    }

    private func providerDetail(for provider: IntegrationProvider) -> String {
        switch provider {
        case .google:
            return snapshot.google.connected ? (snapshot.google.email ?? "Connected") : "Calendar events and scheduling"
        case .linear:
            if snapshot.linear.connected {
                return snapshot.linear.teamName.map { "Default team: \($0)" } ?? "Connected"
            }
            return snapshot.jira.connected ? "Disconnect Jira before connecting Linear" : "Create and sync tasks"
        case .jira:
            if snapshot.jira.connected {
                return snapshot.jira.projectName.map { "Default project: \($0)" } ?? snapshot.jira.siteName ?? "Connected"
            }
            return snapshot.linear.connected ? "Disconnect Linear before connecting Jira" : "Create and sync tasks"
        case .slack:
            return snapshot.slack.connected ? (snapshot.slack.workspaceName ?? "Connected") : "Share updates and monitor channels"
        case .vercel:
            return snapshot.vercel.connected ? (snapshot.vercel.accountName ?? snapshot.vercel.accountEmail ?? "Connected") : "Read deployments, logs and billing"
        }
    }

    @ViewBuilder
    private func primaryTrailing(for provider: IntegrationProvider) -> some View {
        if isConnected(provider) {
            connectedTrailing(for: provider)
        } else if canConnect(provider) {
            PillActionButton(
                "Connect",
                busy: connectingProvider == provider,
                action: { connect(provider) }
            )
        } else {
            Chip(connectDisabledReason(for: provider) ?? "Unavailable", tint: .muted)
        }
    }

    @ViewBuilder
    private func connectedTrailing(for provider: IntegrationProvider) -> some View {
        HStack(spacing: 8) {
            Chip("Connected", tint: .success, systemImage: "checkmark")
            if canConnectProviderControls {
                disconnectButton(for: provider)
            } else {
                Chip("Admin only", tint: .muted)
            }
        }
    }

    private func disconnectButton(for provider: IntegrationProvider) -> some View {
        Button { disconnect(provider) } label: {
            ZStack {
                Circle()
                    .fill(CBColors.record.opacity(0.14))
                    .overlay(
                        Circle()
                            .strokeBorder(CBColors.record.opacity(0.28), lineWidth: 0.5)
                    )
                if disconnectingProvider == provider {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color(hex: 0xfca5a5))
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(hex: 0xfca5a5))
                }
            }
            .frame(width: 32, height: 32)
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .disabled(disconnectingProvider != nil)
        .accessibilityLabel("Disconnect \(provider.label)")
    }

    private func primaryAction(for provider: IntegrationProvider) -> (() -> Void)? {
        if isConnected(provider) || !canConnect(provider) {
            return nil
        }
        return { connect(provider) }
    }

    @ViewBuilder
    private func accessRows(for provider: IntegrationProvider) -> some View {
        SettingsRow(
            systemImage: "person.2",
            title: "Who can use",
            detail: canConfigureProviderControls ? "Edit allowed workspace roles" : "Ask an admin to change access",
            trailing: { EmptyView() }
        )
        ForEach(["member", "admin", "owner"], id: \.self) { role in
            let enabled = allowedRoles(for: provider).contains(role)
            SettingsRow(
                systemImage: roleSymbol(role),
                title: role.capitalized,
                detail: role == "member" ? "Regular workspace members" : nil,
                action: canConfigureProviderControls ? { toggleRole(role, for: provider) } : nil,
                trailing: {
                    if canConfigureProviderControls {
                        Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(enabled ? CBColors.accent : CBColors.muted)
                    } else if enabled {
                        SettingsCheckmark(selected: true)
                    } else {
                        EmptyView()
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func configurationRows(for provider: IntegrationProvider) -> some View {
        switch provider {
        case .linear:
            if snapshot.linear.connected {
                defaultLinearTeamRows
            }
        case .jira:
            if snapshot.jira.connected {
                defaultJiraProjectRows
            }
        case .slack:
            if snapshot.slack.connected {
                slackMonitorRows
            }
        case .google, .vercel:
            EmptyView()
        }
    }

    private var defaultLinearTeamRows: some View {
        Group {
            SettingsRow(
                systemImage: "target",
                title: "Default team",
                detail: canConfigureProviderControls ? "Choose where new tasks are created" : "Ask an admin to change this",
                trailing: { EmptyView() }
            )
            if canConfigureProviderControls && !linearTeams.isEmpty {
                Picker("Default Linear team", selection: Binding(
                    get: { snapshot.linear.teamId ?? "" },
                    set: { setLinearDefaultTeam($0) }
                )) {
                    Text("None").tag("")
                    ForEach(linearTeams) { team in
                        Text("\(team.name) (\(team.key))").tag(team.teamId)
                    }
                }
                .pickerStyle(.inline)
                .padding(.horizontal, 16)
            } else {
                SettingsRow(
                    systemImage: nil,
                    title: snapshot.linear.teamName ?? "No default team",
                    detail: nil,
                    trailing: { EmptyView() }
                )
            }
        }
    }

    private var defaultJiraProjectRows: some View {
        Group {
            SettingsRow(
                systemImage: "folder",
                title: "Default project",
                detail: canConfigureProviderControls ? "Choose where new tasks are created" : "Ask an admin to change this",
                trailing: { EmptyView() }
            )
            if canConfigureProviderControls && !jiraProjects.isEmpty {
                Picker("Default Jira project", selection: Binding(
                    get: { snapshot.jira.projectId ?? "" },
                    set: { setJiraDefaultProject($0) }
                )) {
                    Text("None").tag("")
                    ForEach(jiraProjects) { project in
                        Text("\(project.name) (\(project.key))").tag(project.projectId)
                    }
                }
                .pickerStyle(.inline)
                .padding(.horizontal, 16)
            } else {
                SettingsRow(
                    systemImage: nil,
                    title: snapshot.jira.projectName ?? "No default project",
                    detail: nil,
                    trailing: { EmptyView() }
                )
            }
        }
    }

    private var slackMonitorRows: some View {
        Group {
            SettingsRow(
                systemImage: "dot.radiowaves.left.and.right",
                title: "Monitored channels",
                detail: canConfigureProviderControls ? "Manage channel monitors" : "Ask an admin to manage monitors",
                trailing: { EmptyView() }
            )
            ForEach(slackMonitors) { monitor in
                SettingsRow(
                    systemImage: monitor.isActive ? "bell" : "bell.slash",
                    title: monitor.channelName ?? monitor.channelId,
                    detail: monitor.monitorThreads ? "Threads included" : "Channel messages only",
                    action: canConfigureProviderControls ? { toggleSlackMonitor(monitor) } : nil,
                    trailing: {
                        if canConfigureProviderControls {
                            Button { deleteSlackMonitor(monitor) } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CBColors.record)
                            }
                            .buttonStyle(.cbPress(scale: 0.9, pressedOpacity: 0.82))
                        } else {
                            Chip(monitor.isActive ? "Active" : "Paused", tint: .muted)
                        }
                    }
                )
            }
            if canConfigureProviderControls {
                Picker("Add channel monitor", selection: $selectedSlackChannelId) {
                    Text("Select channel").tag("")
                    ForEach(slackChannels.filter { channel in
                        !slackMonitors.contains(where: { $0.channelId == channel.id })
                    }) { channel in
                        Text("#\(channel.name)").tag(channel.id)
                    }
                }
                .pickerStyle(.menu)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                SettingsRow(
                    systemImage: "plus",
                    title: "Add monitor",
                    detail: selectedSlackChannelId.isEmpty ? "Select a channel first" : nil,
                    action: selectedSlackChannelId.isEmpty ? nil : { addSlackMonitor() },
                    trailing: { EmptyView() }
                )
            }
        }
    }

    private var canConnectProviderControls: Bool {
        let role = permissions?.role
        return role == "admin" || role == "owner" || (permissions?.permissions.contains("integration:connect") == true)
    }

    private var canConfigureProviderControls: Bool {
        permissions?.permissions.contains("integration:configure") == true
    }

    private var canUsePremiumIntegrations: Bool {
        entitlement?.gates.canUsePremiumIntegrations != false
    }

    private func canConnect(_ provider: IntegrationProvider) -> Bool {
        connectDisabledReason(for: provider) == nil
    }

    private func connectDisabledReason(for provider: IntegrationProvider) -> String? {
        if provider != .google && !canUsePremiumIntegrations {
            return "Upgrade required"
        }
        if provider != .google && !canConnectProviderControls {
            return "Admin only"
        }
        if blockedByTaskProvider(provider) {
            return provider == .linear ? "Jira is connected" : "Linear is connected"
        }
        return nil
    }

    private func blockedByTaskProvider(_ provider: IntegrationProvider) -> Bool {
        (provider == .linear && snapshot.jira.connected) || (provider == .jira && snapshot.linear.connected)
    }

    private func allowedRoles(for provider: IntegrationProvider) -> [String] {
        settings.first(where: { $0.integrationType == provider.rawValue })?.allowedRoles ?? ["member", "admin", "owner"]
    }

    private func roleSymbol(_ role: String) -> String {
        switch role {
        case "owner": return "crown"
        case "admin": return "shield"
        default: return "person"
        }
    }

    // MARK: - Connect flow

    private func connect(_ provider: IntegrationProvider) {
        guard connectingProvider == nil, canConnect(provider) else { return }
        connectingProvider = provider
        Task {
            defer { connectingProvider = nil }
            do {
                let url = try await fetchConnectURL(for: provider)
                let callbackURL = try await presentWebAuth(url: url)
                try validateOAuthCallback(callbackURL, expectedProvider: provider)
                await loadAll()
                presentNotice(title: "Connected", message: provider.label, kind: .success, binding: $notice)
            } catch is CancellationError {
                // User closed the auth sheet — silent cancel.
            } catch {
                presentNotice(title: "Connect failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func fetchConnectURL(for provider: IntegrationProvider) async throws -> URL {
        let urlString: String
        switch provider {
        case .google:
            urlString = try await teamAPI.googleOAuthURL().url
        case .slack:
            urlString = try await teamAPI.slackOAuthURL().url
        case .linear, .jira, .vercel:
            urlString = try await teamAPI.providerOAuthURL(provider: provider.rawValue).url
        }
        guard let url = URL(string: urlString) else {
            throw APIError.invalidParameter("Malformed URL for \(provider.rawValue)")
        }
        return url
    }

    private func validateOAuthCallback(_ callbackURL: URL, expectedProvider: IntegrationProvider) throws {
        let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let items = components?.queryItems ?? []
        let provider = items.first(where: { $0.name == "provider" })?.value
        let status = items.first(where: { $0.name == "status" })?.value
        let error = items.first(where: { $0.name == "error" })?.value

        if let provider, provider != expectedProvider.rawValue {
            throw APIError.invalidParameter("Unexpected OAuth provider: \(provider)")
        }
        guard status == "success" else {
            throw APIError.invalidParameter(error ?? "Provider authorization failed")
        }
    }

    private func disconnect(_ provider: IntegrationProvider) {
        guard canConnectProviderControls, disconnectingProvider == nil else { return }
        disconnectingProvider = provider
        Task {
            defer { disconnectingProvider = nil }
            do {
                if provider == .google {
                    try await teamAPI.disconnectGoogle()
                } else {
                    try await teamAPI.disconnect(provider: provider.rawValue)
                }
                await loadAll()
                presentNotice(title: "Disconnected", message: provider.label, kind: .success, binding: $notice)
            } catch {
                presentNotice(title: "Disconnect failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func toggleRole(_ role: String, for provider: IntegrationProvider) {
        guard canConfigureProviderControls, configuringProvider == nil else { return }
        var roles = allowedRoles(for: provider)
        if roles.contains(role) {
            roles.removeAll { $0 == role }
        } else {
            roles.append(role)
        }
        configuringProvider = provider
        Task {
            defer { configuringProvider = nil }
            do {
                let updated = try await teamAPI.updateIntegrationSettings(type: provider.rawValue, allowedRoles: roles)
                settings.removeAll { $0.integrationType == provider.rawValue }
                settings.append(updated)
                presentNotice(title: "Access updated", message: provider.label, kind: .success, binding: $notice)
            } catch {
                presentNotice(title: "Update failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func setLinearDefaultTeam(_ teamId: String) {
        guard canConfigureProviderControls, !teamId.isEmpty else { return }
        Task {
            do {
                let updated = try await teamAPI.setLinearDefaultTeam(teamId: teamId)
                snapshot = IntegrationsStatusSnapshot(
                    google: snapshot.google,
                    linear: updated,
                    jira: snapshot.jira,
                    slack: snapshot.slack,
                    vercel: snapshot.vercel
                )
                presentNotice(title: "Default team updated", message: "Linear will use this team for new tasks.", kind: .success, binding: $notice)
            } catch {
                presentNotice(title: "Update failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func setJiraDefaultProject(_ projectId: String) {
        guard canConfigureProviderControls, !projectId.isEmpty else { return }
        Task {
            do {
                let updated = try await teamAPI.setJiraDefaultProject(projectId: projectId)
                snapshot = IntegrationsStatusSnapshot(
                    google: snapshot.google,
                    linear: snapshot.linear,
                    jira: updated,
                    slack: snapshot.slack,
                    vercel: snapshot.vercel
                )
                presentNotice(title: "Default project updated", message: "Jira will use this project for new tasks.", kind: .success, binding: $notice)
            } catch {
                presentNotice(title: "Update failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func addSlackMonitor() {
        guard let channel = slackChannels.first(where: { $0.id == selectedSlackChannelId }) else { return }
        Task {
            do {
                let monitor = try await teamAPI.createSlackChannelMonitor(channel: channel)
                slackMonitors.removeAll { $0.id == monitor.id || $0.channelId == monitor.channelId }
                slackMonitors.insert(monitor, at: 0)
                selectedSlackChannelId = ""
                presentNotice(title: "Monitor added", message: channel.name, kind: .success, binding: $notice)
            } catch {
                presentNotice(title: "Update failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func toggleSlackMonitor(_ monitor: SlackChannelMonitor) {
        Task {
            do {
                let updated = try await teamAPI.updateSlackChannelMonitor(id: monitor.id, isActive: !monitor.isActive)
                slackMonitors.removeAll { $0.id == updated.id }
                slackMonitors.insert(updated, at: 0)
            } catch {
                presentNotice(title: "Update failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    private func deleteSlackMonitor(_ monitor: SlackChannelMonitor) {
        Task {
            do {
                try await teamAPI.deleteSlackChannelMonitor(id: monitor.id)
                slackMonitors.removeAll { $0.id == monitor.id }
            } catch {
                presentNotice(title: "Delete failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }

    // MARK: - Loading

    private func loadAll() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        do {
            async let loadedSnapshot = teamAPI.integrationsStatus()
            async let loadedSettings = teamAPI.listIntegrationSettings()
            async let loadedPermissions = teamAPI.myPermissions()
            async let loadedEntitlement = try? teamAPI.billingEntitlement()

            let loaded = try await loadedSnapshot
            snapshot = loaded
            SettingsDataCache.save(loaded, for: .integrationsStatus, owner: cacheOwner)
            settings = try await loadedSettings
            permissions = try await loadedPermissions
            entitlement = await loadedEntitlement
            await loadProviderConfiguration(for: loaded)
            loadError = nil
        } catch {
            loadError = userFacingMessage(for: error)
        }
    }

    private func loadProviderConfiguration(for loaded: IntegrationsStatusSnapshot) async {
        if loaded.linear.connected, canConfigureProviderControls {
            linearTeams = (try? await teamAPI.linearTeams()) ?? []
        } else {
            linearTeams = []
        }
        if loaded.jira.connected, canConfigureProviderControls {
            jiraProjects = (try? await teamAPI.jiraProjects()) ?? []
        } else {
            jiraProjects = []
        }
        if loaded.slack.connected, canConfigureProviderControls {
            async let channels = try? teamAPI.slackChannels()
            async let monitors = try? teamAPI.slackChannelMonitors()
            slackChannels = await channels ?? []
            slackMonitors = await monitors ?? []
        } else if loaded.slack.connected {
            slackMonitors = (try? await teamAPI.slackChannelMonitors()) ?? []
            slackChannels = []
        } else {
            slackChannels = []
            slackMonitors = []
        }
    }

}

// MARK: - Permissions

struct PermissionsScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Bindable var permissions: PermissionsService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Permissions") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Permissions", subtitle: "Collabute needs these so it can capture audio, notify you and follow along during meetings.")

                    SettingsGroup {
                        permissionRow(
                            title: "Microphone",
                            detail: "Capture your voice during meetings",
                            icon: "mic",
                            status: permissions.microphone,
                            action: { _ = await permissions.requestMicrophone() }
                        )
                        permissionRow(
                            title: "Notifications",
                            detail: "Reminders before meetings start",
                            icon: "bell",
                            status: permissions.notifications,
                            action: { _ = await permissions.requestNotifications() }
                        )
                        permissionRow(
                            title: "Calendar",
                            detail: "Auto-match recordings to events",
                            icon: "calendar",
                            status: permissions.calendar,
                            action: { _ = await permissions.requestCalendar() }
                        )
                        permissionRow(
                            title: "Contacts",
                            detail: "Suggest attendees and assignees",
                            icon: "person.2",
                            status: permissions.contacts,
                            action: { _ = await permissions.requestContacts() }
                        )
                    }

                    SettingsGroup(
                        label: "Background",
                        footer: "Background Audio lets Collabute keep transcribing when the app is not in focus."
                    ) {
                        toggleRow(icon: "waveform", title: "Background audio", detail: "Record while the app is in background", binding: $prefs.bgAudio)
                        toggleRow(icon: "clock", title: "Always-on Siri handoff", detail: "Continue conversations between devices", binding: $prefs.siriHandoff)
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { permissions.refresh() }
    }

    private func permissionRow(
        title: String, detail: String, icon: String,
        status: PermissionsService.Status,
        action: @escaping () async -> Void
    ) -> some View {
        SettingsRow(systemImage: icon, title: title, detail: detail, trailing: {
            permissionTrailing(status: status, action: action)
        })
    }

    /// Returns an `AnyView` so the switch's heterogeneous case branches
    /// (Chip, Button, Text) resolve to a single concrete type. This sidesteps
    /// a subtle @ViewBuilder + switch + generic-Trailing inference issue
    /// where the trailing expression was parsed as an unused statement.
    private func permissionTrailing(
        status: PermissionsService.Status,
        action: @escaping () async -> Void
    ) -> AnyView {
        switch status {
        case .granted:
            return AnyView(Chip("Granted", tint: .success, systemImage: "checkmark"))
        case .denied:
            return AnyView(
                Button { openSettings() } label: { Chip("Open Settings", tint: .record) }
                    .buttonStyle(.cbPress(scale: 0.96, pressedOpacity: 0.86))
            )
        case .restricted:
            return AnyView(Chip("Restricted", tint: .muted))
        case .notDetermined:
            return AnyView(
                PillActionButton("Enable") { Task { await action() } }
            )
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Shared helpers (file-private)

@ViewBuilder
func pageHeader(_ title: String, subtitle: String?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title)
            .font(.system(size: 28, weight: .bold))
            .tracking(-0.6)
            .foregroundStyle(CBColors.fg)
        if let subtitle {
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(CBColors.muted)
                .lineSpacing(3)
        }
    }
    .padding(.horizontal, 22)
    .padding(.top, 12)
    .padding(.bottom, 20)
    .frame(maxWidth: .infinity, alignment: .leading)
}

@ViewBuilder
@MainActor
func toggleRow(icon: String? = nil, title: String, detail: String? = nil, binding: Binding<Bool>) -> some View {
    SettingsToggleRow(systemImage: icon, title: title, detail: detail, isOn: binding)
}

// MARK: - Billing

struct BillingScreen: View {
    let teamAPI: TeamAPI
    let cacheOwner: String?
    @Environment(\.dismiss) private var dismiss
    @State private var status: BillingStatusResponse?
    @State private var entitlement: BillingEntitlementResponse?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var openingPortal = false
    @State private var notice: SettingsNotice?

    init(teamAPI: TeamAPI, initialTier: String? = nil, cacheOwner: String?) {
        self.teamAPI = teamAPI
        self.cacheOwner = cacheOwner
        if let cached = SettingsDataCache.load(.billing, owner: cacheOwner, as: CachedBillingSettings.self) {
            _status = State(initialValue: cached.status)
            _entitlement = State(initialValue: cached.entitlement)
        } else {
            let tier = initialTier?.isEmpty == false ? initialTier! : "free"
            _status = State(initialValue: BillingStatusResponse(
                subscribed: tier != "free",
                status: nil,
                currentTier: tier,
                billingInterval: nil,
                currentPeriodEnd: nil
            ))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Plan & billing") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Plan & billing", subtitle: "Manage your subscription and invoices.")
                    if let notice {
                        SettingsNoticeBanner(notice: notice)
                    }

                    if let status {
                        planCard(status)
                        if let entitlement, status.currentTier == "free" {
                            usageGroup(entitlement)
                        }
                        if let entitlement, entitlement.requiresPlanUpgrade {
                            upsellGroup(entitlement)
                        }
                        manageGroup(status)
                    } else if let loadError {
                        SettingsErrorCard(
                            title: "Couldn't load billing",
                            message: loadError,
                            retry: { Task { await load() } }
                        )
                    }

                    Color.clear.frame(height: 120)
                }
            }
            .refreshable { await load() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    // MARK: - Usage / upsell

    /// Mirrors desktop `billing-settings.tsx:367-409` — two thin progress
    /// bars showing meetings and AI actions usage against the free quota.
    private func usageGroup(_ e: BillingEntitlementResponse) -> some View {
        SettingsGroup(label: "Current usage") {
            VStack(spacing: 14) {
                usageBar(
                    title: "Meetings",
                    used: e.usage.meetingsUsed,
                    limit: e.freeQuota.meetingsLimit
                )
                usageBar(
                    title: "AI actions",
                    used: e.usage.aiActionsUsed,
                    limit: e.freeQuota.aiActionsLimit
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private func usageBar(title: String, used: Int, limit: Int) -> some View {
        let pct = limit > 0 ? min(1.0, Double(used) / Double(limit)) : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                Spacer()
                Text("\(used) / \(limit)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(CBColors.muted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                    Capsule()
                        .fill(CBColors.accent)
                        .frame(width: max(2, geo.size.width * pct))
                }
            }
            .frame(height: 6)
        }
    }

    /// Mirrors desktop `billing-settings.tsx:329-365` — surfaces the recommended
    /// tier when team size has outgrown the current plan.
    private func upsellGroup(_ e: BillingEntitlementResponse) -> some View {
        let target = getDefaultPaidTier(requiredTier: e.requiredTier)
        return SettingsGroup(label: "Recommended") {
            HStack(spacing: 12) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(CBColors.accent.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(CBColors.accent.opacity(0.3), lineWidth: 0.5)
                            )
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your team size requires \(displayTierLabel(target))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                    Text("\(e.acceptedMemberCount) active · \(e.pendingInviteCount) pending")
                        .font(.system(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func planCard(_ s: BillingStatusResponse) -> some View {
        SettingsGroup(label: "Current plan") {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(CBColors.accent.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(CBColors.accent.opacity(0.3), lineWidth: 0.5)
                            )
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.displayTier)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(CBColors.fg)
                    Text(planSubtitle(s))
                        .font(.system(size: 12))
                        .foregroundStyle(CBColors.muted)
                }
                Spacer()
                Chip(
                    s.subscribed ? "Active" : "Free",
                    tint: s.subscribed ? .success : .muted,
                    systemImage: s.subscribed ? "checkmark" : nil
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private func manageGroup(_ s: BillingStatusResponse) -> some View {
        SettingsGroup(
            footer: s.subscribed
                ? "Opens the Stripe customer portal to change plan, update payment method, or view invoices."
                : "Upgrade to unlock unlimited meetings, summaries and teammate seats."
        ) {
            SettingsRow(
                systemImage: s.subscribed ? "creditcard" : "sparkles",
                title: s.subscribed ? "Manage billing" : "Upgrade plan",
                detail: openingPortal ? "Opening…" : nil,
                action: { openPortal() }
            ) {
                if openingPortal {
                    ProgressView().controlSize(.small).tint(CBColors.muted)
                } else {
                    SettingsChevron()
                }
            }
        }
    }

    private func planSubtitle(_ s: BillingStatusResponse) -> String {
        var parts: [String] = []
        if let interval = s.displayInterval { parts.append(interval) }
        if let status = s.status { parts.append(status.capitalized) }
        if let renew = s.currentPeriodEnd, s.subscribed {
            parts.append("Renews \(renew.prefix(10))")
        }
        if parts.isEmpty, s.subscribed {
            return "Subscription details refresh automatically"
        }
        return parts.isEmpty ? "No subscription" : parts.joined(separator: " · ")
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let statusTask: BillingStatusResponse = teamAPI.billingStatus()
        async let entitlementTask: BillingEntitlementResponse = teamAPI.billingEntitlement()
        do {
            let loadedStatus = try await statusTask
            // Entitlement is non-fatal — billing screen still renders status +
            // portal even if it 404s for older orgs.
            let loadedEntitlement = try? await entitlementTask
            status = loadedStatus
            entitlement = loadedEntitlement
            SettingsDataCache.save(
                CachedBillingSettings(status: loadedStatus, entitlement: loadedEntitlement),
                for: .billing,
                owner: cacheOwner
            )
            loadError = nil
        } catch {
            loadError = userFacingMessage(for: error)
        }
    }

    private func openPortal() {
        guard !openingPortal else { return }
        openingPortal = true
        Task {
            defer { openingPortal = false }
            do {
                let response = try await teamAPI.billingPortal()
                guard let url = URL(string: response.url) else {
                    presentNotice(title: "Billing failed", message: "Couldn't open billing.", kind: .warning, binding: $notice)
                    return
                }
                try await presentWebAuth(url: url)
                // Refresh to pick up any tier change on return.
                await load()
            } catch is CancellationError {
                // User closed the portal sheet.
            } catch {
                presentNotice(title: "Billing failed", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
    }
}
