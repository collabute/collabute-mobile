import SwiftUI
import DesignSystem
import Auth

// MARK: - Settings Home

struct SettingsHomeView: View {
    @Bindable var prefs: SettingsPrefs
    let auth: AuthService
    let teamAPI: TeamAPI
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Settings") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings")
                        .font(.system(size: 32, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, 22)
                        .padding(.top, 12)
                        .padding(.bottom, 18)

                    SettingsGroup(label: "Account") {
                        NavigationLink(value: ProfileRoute.members) {
                            accountRow
                        }.buttonStyle(.plain)
                    }

                    SettingsGroup(label: "App") {
                        NavigationLink(value: ProfileRoute.appearance) {
                            SettingsRow(
                                systemImage: "sparkles",
                                title: "Appearance",
                                detail: prefs.theme.label
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                        NavigationLink(value: ProfileRoute.recording) {
                            SettingsRow(
                                systemImage: "mic",
                                title: "Recording",
                                detail: recordingSummary
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                        NavigationLink(value: ProfileRoute.notifications) {
                            SettingsRow(
                                systemImage: "bell",
                                title: "Notifications",
                                detail: "Meetings, mentions, tasks"
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                        NavigationLink(value: ProfileRoute.ai) {
                            SettingsRow(
                                systemImage: "wand.and.stars",
                                title: "AI assistant",
                                detail: "\(prefs.aiModel.rawValue) · \(prefs.aiTone.rawValue)"
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                    }

                    SettingsGroup(label: "Workspace") {
                        if let orgName = currentUser?.organizationName {
                            SettingsRow(
                                systemImage: "folder",
                                title: "Organization",
                                detail: orgName,
                                action: {}
                            ) { SettingsChevron() }
                        }
                        NavigationLink(value: ProfileRoute.members) {
                            SettingsRow(
                                systemImage: "person.2",
                                title: "Team",
                                detail: "View members"
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                        NavigationLink(value: ProfileRoute.integrations) {
                            SettingsRow(
                                systemImage: "link",
                                title: "Integrations",
                                detail: "Manage connections"
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                        NavigationLink(value: ProfileRoute.billing) {
                            SettingsRow(
                                systemImage: "creditcard",
                                title: "Billing",
                                detail: currentUser?.plan?.capitalized ?? "View plan"
                            ) { SettingsChevron() }
                        }.buttonStyle(.plain)
                    }

                    SettingsGroup(
                        label: "About",
                        footer: "Your privacy matters — we only store what you ask us to."
                    ) {
                        SettingsRow(systemImage: "checkmark.seal", title: "What's new", action: {}) { SettingsChevron() }
                        SettingsRow(systemImage: "gift", title: "Refer a friend", detail: "Get 1 month free", action: {}) { SettingsChevron() }
                        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
                        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
                        SettingsRow(systemImage: "info.circle", title: "Version", detail: "\(version) (\(build))") { EmptyView() }
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }

    private var recordingSummary: String {
        let transcribe = prefs.autoTranscribe ? "Auto-transcribe on" : "Manual only"
        let pill = prefs.pillEnabled ? "Pill on" : "Pill off"
        return "\(transcribe) · \(pill)"
    }

    private var currentUser: AuthUser? {
        switch auth.state {
        case .signedIn(let u), .sessionExpired(let u): return u
        default: return nil
        }
    }

    private var accountRow: some View {
        let name = currentUser?.name ?? currentUser?.email ?? "Account"
        let email = currentUser?.email ?? ""
        return SettingsRow(
            title: name,
            detail: email,
            leading: {
                Circle()
                    .fill(LinearGradient(
                        colors: [CBColors.accent, CBColors.purple],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Text(String(name.prefix(1)))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                    )
            },
            trailing: { SettingsChevron() }
        )
    }
}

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
        .navigationBarHidden(true)
    }

    private var themeSwatches: some View {
        HStack(spacing: 10) {
            ForEach(AppTheme.allCases, id: \.self) { mode in
                Button {
                    prefs.theme = mode
                } label: {
                    themeCard(mode)
                }
                .buttonStyle(.plain)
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
                    .buttonStyle(.plain)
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
        .navigationBarHidden(true)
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
                        SettingsRow(title: "From", detail: "10:00 PM", action: {}) { SettingsChevron() }
                        SettingsRow(title: "To",   detail: "7:00 AM",  action: {}) { SettingsChevron() }
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}

// MARK: - AI

struct AISettingsScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "AI assistant") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("AI assistant", subtitle: "Tune how the assistant thinks, writes and remembers across your meetings.")

                    SettingsGroup(label: "Model") {
                        ForEach(AIModel.allCases, id: \.self) { m in
                            SettingsRow(
                                title: m.rawValue,
                                detail: m.description,
                                action: { prefs.aiModel = m }
                            ) {
                                SettingsCheckmark(selected: prefs.aiModel == m)
                            }
                        }
                    }

                    SettingsGroup(label: "Writing tone") {
                        HStack(spacing: 8) {
                            ForEach(AITone.allCases, id: \.self) { t in
                                let active = prefs.aiTone == t
                                Button { prefs.aiTone = t } label: {
                                    Text(t.rawValue)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(active ? .white : CBColors.fg)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(
                                            Capsule().fill(active ? CBColors.accent : Color.white.opacity(0.05))
                                                .overlay(
                                                    Capsule().strokeBorder(active ? CBColors.accent : CBColors.hair, lineWidth: 0.5)
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }

                    SettingsGroup(
                        label: "Memory",
                        footer: "Memory gives the AI context about you, your team and past decisions. Wipe anytime."
                    ) {
                        toggleRow(icon: "sparkles", title: "Cross-meeting memory", binding: $prefs.memEnabled)
                        SettingsRow(systemImage: "folder", title: "Connected knowledge", detail: "Linear, Slack, Notion", action: {}) { SettingsChevron() }
                        SettingsRow(systemImage: "trash", title: "Clear memory", danger: true, action: {}) { EmptyView() }
                    }

                    SettingsGroup(label: "Safety") {
                        toggleRow(title: "Require confirmation for actions", detail: "Tasks, calendar, messages", binding: $prefs.aiConfirm)
                        toggleRow(title: "Share conversations with team", binding: $prefs.aiShare)
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}

// MARK: - Integrations

struct IntegrationEntry: Hashable {
    let id: String
    let label: String
    let status: String  // "connected" | "needs_reauth" | "disconnected"
    let hint: String
    let symbol: String
    let color: Color
}

struct IntegrationsSettingsScreen: View {
    let teamAPI: TeamAPI
    @Environment(\.dismiss) private var dismiss
    @State private var integrations: [IntegrationSetting] = []
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Integrations") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Integrations", subtitle: "Where action items and context flow to, from your meetings.")

                    if isLoading {
                        ProgressView()
                            .tint(CBColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if integrations.isEmpty {
                        Text("No integrations configured yet.")
                            .font(.system(size: 13))
                            .foregroundStyle(CBColors.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        let enabled = integrations.filter { $0.enabled }
                        if !enabled.isEmpty {
                            SettingsGroup(label: "Connected") {
                                ForEach(enabled) { i in
                                    integrationRow(i, trailing: { Chip("Connected", tint: .success, systemImage: "checkmark") })
                                }
                            }
                        }
                        let disabled = integrations.filter { !$0.enabled }
                        if !disabled.isEmpty {
                            SettingsGroup(label: "Available") {
                                ForEach(disabled) { i in
                                    integrationRow(i, trailing: { connectButton })
                                }
                            }
                        }
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .navigationBarHidden(true)
        .task { await loadIntegrations() }
    }

    private func loadIntegrations() async {
        isLoading = true
        defer { isLoading = false }
        do {
            integrations = try await teamAPI.listIntegrations()
        } catch {
            // Silently fail — UI shows empty state.
        }
    }

    private var connectButton: some View {
        Text("Connect")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CBColors.fg)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(
                Capsule().fill(Color.white.opacity(0.05))
                    .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
            )
    }

    private func integrationSymbol(_ type: String) -> String {
        switch type.lowercased() {
        case let s where s.contains("linear"): return "chart.bar"
        case let s where s.contains("slack"): return "bubble.left.and.bubble.right"
        case let s where s.contains("calendar"), let s where s.contains("google"): return "calendar"
        case let s where s.contains("notion"): return "doc.text"
        case let s where s.contains("jira"): return "square.stack"
        default: return "link"
        }
    }

    private func integrationColor(_ type: String) -> Color {
        switch type.lowercased() {
        case let s where s.contains("linear"): return Color(hex: 0x5E6AD2)
        case let s where s.contains("slack"): return Color(hex: 0xE01E5A)
        case let s where s.contains("calendar"), let s where s.contains("google"): return Color(hex: 0x4285F4)
        case let s where s.contains("notion"): return Color.white
        case let s where s.contains("jira"): return Color(hex: 0x2684FF)
        default: return CBColors.accent
        }
    }

    @ViewBuilder
    private func integrationRow<T: View>(_ i: IntegrationSetting, @ViewBuilder trailing: () -> T) -> some View {
        let symbol = integrationSymbol(i.integrationType)
        let color = integrationColor(i.integrationType)
        SettingsRow(
            title: i.integrationType.capitalized,
            detail: i.installedBy != nil ? "Installed" : "Not connected",
            leading: {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(color.opacity(0.15))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.3), lineWidth: 0.5)
                        )
                    Image(systemName: symbol)
                        .font(.system(size: 14))
                        .foregroundStyle(color)
                }
                .frame(width: 32, height: 32)
            },
            trailing: trailing
        )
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
        .navigationBarHidden(true)
        .onAppear { permissions.refresh() }
    }

    @ViewBuilder
    private func permissionRow(
        title: String, detail: String, icon: String,
        status: PermissionsService.Status,
        action: @escaping () async -> Void
    ) -> some View {
        SettingsRow(systemImage: icon, title: title, detail: detail) {
            switch status {
            case .granted:       Chip("Granted", tint: .success, systemImage: "checkmark")
            case .denied:        Button { openSettings() } label: { Chip("Open Settings", tint: .record) }.buttonStyle(.plain)
            case .restricted:    Chip("Restricted", tint: .muted)
            case .notDetermined: Button { Task { await action() } } label: {
                    Text("Enable")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color.white.opacity(0.05))
                                .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
                        )
                }.buttonStyle(.plain)
            }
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
func toggleRow(icon: String? = nil, title: String, detail: String? = nil, binding: Binding<Bool>) -> some View {
    SettingsToggleRow(systemImage: icon, title: title, detail: detail, isOn: binding)
}
