import SwiftUI
import AuthenticationServices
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
                action: { withAnimation(.easeInOut(duration: 0.22)) { expanded.toggle() } }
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
    @State private var loadError: String?
    @State private var connectingProvider: String?
    @State private var authSession: ASWebAuthenticationSession?
    @State private var toast: String?

    /// The five providers the backend's /api/auth/integration-code endpoint
    /// accepts today. Google Calendar is handled via WorkOS Pipes (a different
    /// flow) so it doesn't appear here.
    private let availableProviders: [(id: String, label: String)] = [
        ("linear", "Linear"),
        ("slack", "Slack"),
        ("notion", "Notion"),
        ("zoom", "Zoom"),
        ("outlook", "Outlook"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Integrations") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Integrations", subtitle: "Where action items and context flow to, from your meetings.")

                    if isLoading && integrations.isEmpty {
                        ProgressView()
                            .tint(CBColors.accent)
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
                        availableSection
                        if let loadError {
                            Text(loadError)
                                .font(.system(size: 12))
                                .foregroundStyle(CBColors.warning)
                                .padding(.horizontal, 22)
                                .padding(.top, 8)
                        }
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadIntegrations() }
        .overlay(alignment: .bottom) { toastBanner }
    }

    @ViewBuilder
    private var availableSection: some View {
        // Show any backend-known-disabled integrations first, then the
        // canonical provider list for ones the user hasn't connected yet.
        let connectedIds = Set(integrations.filter { $0.enabled }.map { $0.integrationType.lowercased() })
        let disconnected = availableProviders.filter { !connectedIds.contains($0.id) }
        if !disconnected.isEmpty {
            SettingsGroup(label: "Available") {
                ForEach(disconnected, id: \.id) { provider in
                    availableProviderRow(id: provider.id, label: provider.label)
                }
            }
        }
    }

    private func availableProviderRow(id: String, label: String) -> some View {
        let color = integrationColor(id)
        return SettingsRow(
            title: label,
            detail: id == connectingProvider ? "Opening…" : "Not connected",
            action: { connect(provider: id) },
            leading: {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(color.opacity(0.15))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.3), lineWidth: 0.5)
                        )
                    Image(systemName: integrationSymbol(id))
                        .font(.system(size: 14))
                        .foregroundStyle(color)
                }
                .frame(width: 32, height: 32)
            },
            trailing: { connectButton(busy: id == connectingProvider) }
        )
    }

    private func connect(provider: String) {
        guard connectingProvider == nil else { return }
        connectingProvider = provider
        Task {
            defer { connectingProvider = nil }
            do {
                let response = try await teamAPI.integrationCode(provider: provider)
                guard let url = URL(string: response.connectUrl) else {
                    showToast("Couldn't open \(provider) — malformed URL")
                    return
                }
                try await openOAuth(url: url)
                // Refresh the list after the flow completes so the provider
                // appears in Connected.
                await loadIntegrations()
                showToast("Connected to \(provider)")
            } catch is CancellationError {
                // User closed the auth sheet — silent cancel, no toast.
            } catch {
                showToast("Connect failed: \((error as? APIError)?.userMessage ?? error.localizedDescription)")
            }
        }
    }

    private func openOAuth(url: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: "collabute-mobile"
            ) { _, error in
                if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    cont.resume(throwing: CancellationError())
                } else if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: ())
                }
            }
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = IntegrationsPresentationAnchor.shared
            self.authSession = session
            if !session.start() {
                cont.resume(throwing: NSError(domain: "collabute.integrations", code: -1))
            }
        }
    }

    private func loadIntegrations() async {
        isLoading = true
        defer { isLoading = false }
        do {
            integrations = try await teamAPI.listIntegrations()
            loadError = nil
        } catch {
            loadError = (error as? APIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func connectButton(busy: Bool) -> some View {
        HStack(spacing: 4) {
            if busy {
                ProgressView().controlSize(.small).tint(CBColors.fg)
            }
            Text(busy ? "…" : "Connect")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CBColors.fg)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(
            Capsule().fill(CBColors.accent.opacity(0.2))
                .overlay(Capsule().strokeBorder(CBColors.accent.opacity(0.4), lineWidth: 0.5))
        )
    }

    private func showToast(_ message: String) {
        withAnimation(.easeOut) { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(.easeIn) { toast = nil }
        }
    }

    @ViewBuilder
    private var toastBanner: some View {
        if let toast {
            Text(toast)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(CBColors.card, in: Capsule())
                .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
                .padding(.bottom, 40)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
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
                    .buttonStyle(.plain)
            )
        case .restricted:
            return AnyView(Chip("Restricted", tint: .muted))
        case .notDetermined:
            return AnyView(
                Button { Task { await action() } } label: {
                    Text("Enable")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color.white.opacity(0.05))
                                .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
                        )
                }
                .buttonStyle(.plain)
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
    @Environment(\.dismiss) private var dismiss
    @State private var status: BillingStatusResponse?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var openingPortal = false
    @State private var portalSession: ASWebAuthenticationSession?
    @State private var toast: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Plan & billing") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Plan & billing", subtitle: "Manage your subscription and invoices.")

                    if isLoading && status == nil {
                        ProgressView()
                            .tint(CBColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if let status {
                        planCard(status)
                        manageGroup(status)
                    } else if let loadError {
                        errorCard(loadError)
                    }

                    Color.clear.frame(height: 120)
                }
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .overlay(alignment: .bottom) { toastBanner }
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

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(CBColors.warning)
            Text("Couldn't load billing")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(CBColors.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Button {
                Task { await load() }
            } label: {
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

    private func planSubtitle(_ s: BillingStatusResponse) -> String {
        var parts: [String] = []
        if let interval = s.displayInterval { parts.append(interval) }
        if let status = s.status { parts.append(status.capitalized) }
        if let renew = s.currentPeriodEnd, s.subscribed {
            parts.append("Renews \(renew.prefix(10))")
        }
        return parts.isEmpty ? "No subscription" : parts.joined(separator: " · ")
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            status = try await teamAPI.billingStatus()
            loadError = nil
        } catch {
            loadError = (error as? APIError)?.userMessage ?? error.localizedDescription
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
                    showToast("Couldn't open billing — malformed URL")
                    return
                }
                try await openPortalSession(url: url)
                // Refresh to pick up any tier change on return.
                await load()
            } catch is CancellationError {
                // User closed the portal sheet.
            } catch {
                showToast("Billing failed: \((error as? APIError)?.userMessage ?? error.localizedDescription)")
            }
        }
    }

    private func openPortalSession(url: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: "collabute-mobile"
            ) { _, error in
                if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    cont.resume(throwing: CancellationError())
                } else if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: ())
                }
            }
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = IntegrationsPresentationAnchor.shared
            self.portalSession = session
            if !session.start() {
                cont.resume(throwing: NSError(domain: "collabute.billing", code: -1))
            }
        }
    }

    private func showToast(_ message: String) {
        withAnimation(.easeOut) { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(.easeIn) { toast = nil }
        }
    }

    @ViewBuilder
    private var toastBanner: some View {
        if let toast {
            Text(toast)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(CBColors.card, in: Capsule())
                .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
                .padding(.bottom, 40)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - ASWebAuthenticationSession presentation anchor

/// Singleton that vends the key window as the presentation anchor for
/// ASWebAuthenticationSession. Both IntegrationsSettingsScreen and
/// BillingScreen need one, and they share this single instance because
/// the delegate callback is main-actor-isolated and stateless.
final class IntegrationsPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = IntegrationsPresentationAnchor()
    private override init() { super.init() }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Preferred path: the active foreground window from the connected scene.
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
           let window = scene.keyWindow ?? scene.windows.first {
            return window
        }
        // Fallback: any connected window. ASWebAuthenticationSession will
        // still present correctly as long as some window is attached.
        return UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }
            .first ?? ASPresentationAnchor()
    }
}
