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

    private let accentSwatches: [String] = ["B4A5F5", "9CC4EE", "86D6A8", "F3B88A", "F0A3BF", "E6CF8F"]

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
        HStack(spacing: 12) {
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
        .padding(.bottom, 24)
    }

    private func themeCard(_ mode: AppTheme) -> some View {
        let active = prefs.theme == mode
        return VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(swatchGradient(mode))
                .frame(height: 68)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(CBColors.fg.opacity(0.1), lineWidth: 0.5)
                )
                .overlay(alignment: .top) {
                    VStack(spacing: 4) {
                        Capsule().fill(CBColors.fg.opacity(0.4)).frame(height: 6).padding(.horizontal, 8)
                        Capsule().fill(CBColors.fg.opacity(0.2)).frame(height: 4).padding(.horizontal, 20)
                    }.padding(.top, 8)
                }
                .padding(8)
            Text(mode.label)
                .font(.cb(size: 12, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text(mode.description)
                .font(.cb(size: 10))
                .foregroundStyle(CBColors.muted)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(active ? CBColors.accent.opacity(0.1) : CBColors.fg.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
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
            HStack(spacing: 12) {
                ForEach(accentSwatches, id: \.self) { hex in
                    let selected = hex == prefs.accentHex
                    Button { prefs.accentHex = hex } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0xB4A5F5))
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle().strokeBorder(.white, lineWidth: selected ? 2 : 0)
                            )
                            .shadow(
                                color: selected ? Color(hex: UInt32(hex, radix: 16) ?? 0xB4A5F5).opacity(0.6) : .clear,
                                radius: 6
                            )
                    }
                    .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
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
    let teamAPI: TeamAPI
    @Environment(\.dismiss) private var dismiss

    /// Mode per category, as the gateway has it. Nil until loaded.
    @State private var modes: [NotificationCategoryOption: NotificationDelivery]?
    @State private var loadError: String?
    @State private var notice: SettingsNotice?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Notifications") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Notifications", subtitle: nil)
                    if let notice { SettingsNoticeBanner(notice: notice) }

                    SettingsGroup(
                        label: "Delivery",
                        footer: "Right away, gathered into an hourly digest, or not at all. Applies to your inbox and digests, here and on your Mac."
                    ) {
                        if let modes {
                            ForEach(NotificationCategoryOption.allCases.filter { modes[$0] != nil }, id: \.self) { category in
                                deliveryRow(category, mode: modes[category] ?? .immediate)
                            }
                        } else if let loadError {
                            SettingsRow(systemImage: "exclamationmark.triangle", title: "Couldn't load", detail: loadError, action: { Task { await load() } }) {
                                Text("Retry").font(.cb(size: 13, weight: .semibold)).foregroundStyle(CBColors.accent)
                            }
                        } else {
                            SettingsRow(title: "Loading", detail: nil) { ProgressView().controlSize(.small) }
                        }
                    }
                    .padding(.bottom, CBSpacing.l)

                    SettingsGroup(label: "On this iPhone") {
                        toggleRow(title: "Meeting reminders", detail: "When a meeting on your calendar starts, with Record", binding: $prefs.notifUpcoming)
                    }
                    .padding(.bottom, CBSpacing.l)

                    SettingsGroup(
                        label: "Quiet hours",
                        footer: "No sound or vibration during these times. Meeting reminders still come through."
                    ) {
                        toggleRow(title: "Enabled", binding: $prefs.quietEnabled)
                        QuietHoursTimeRow(title: "From", minutes: $prefs.quietStartMinutes)
                        QuietHoursTimeRow(title: "To",   minutes: $prefs.quietEndMinutes)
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

    private func deliveryRow(_ category: NotificationCategoryOption, mode: NotificationDelivery) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(category.label)
                    .font(.cb(size: 15, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                Text(category.detail)
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(category.label, selection: Binding(
                get: { mode },
                set: { set(category, to: $0) }
            )) {
                ForEach(category.choices, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func load() async {
        do {
            let list = try await teamAPI.notificationPreferences()
            var next: [NotificationCategoryOption: NotificationDelivery] = [:]
            for item in list {
                guard let category = NotificationCategoryOption(rawValue: item.category) else { continue }
                next[category] = category.effective(NotificationDelivery(rawValue: item.deliveryMode) ?? .immediate)
            }
            modes = next
            loadError = nil
        } catch {
            if modes == nil { loadError = userFacingMessage(for: error) }
        }
    }

    /// Saves every shown category, like desktop: only ones the gateway listed,
    /// since an older gateway rejects a save with a category it doesn't know.
    private func set(_ category: NotificationCategoryOption, to mode: NotificationDelivery) {
        guard let before = modes, before[category] != mode else { return }
        var next = before
        next[category] = mode
        modes = next
        let body = NotificationCategoryOption.allCases.compactMap { option in
            next[option].map { NotificationPreference(category: option.rawValue, deliveryMode: option.effective($0).rawValue) }
        }
        Task {
            do {
                _ = try await teamAPI.saveNotificationPreferences(body)
            } catch {
                modes = before
                presentNotice(title: "Couldn't save", message: userFacingMessage(for: error), kind: .warning, binding: $notice)
            }
        }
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
                    .font(.cb(size: 12, weight: .semibold))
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
            .font(.cb(size: 28, weight: .bold))
            .tracking(-0.6)
            .foregroundStyle(CBColors.fg)
        if let subtitle {
            Text(subtitle)
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.muted)
                .lineSpacing(3)
        }
    }
    .padding(.horizontal, 24)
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
            VStack(spacing: 16) {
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
            .padding(.vertical, 16)
        }
    }

    private func usageBar(title: String, used: Int, limit: Int) -> some View {
        let pct = limit > 0 ? min(1.0, Double(used) / Double(limit)) : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.cb(size: 12, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                Spacer()
                Text("\(used) / \(limit)")
                    .font(.cbMono(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(CBColors.fg.opacity(0.06))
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
                    .font(.cb(size: 15, weight: .semibold))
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
                        .font(.cb(size: 13, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                    Text("\(e.acceptedMemberCount) active · \(e.pendingInviteCount) pending")
                        .font(.cb(size: 11))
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
                    .font(.cb(size: 18, weight: .semibold))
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
                        .font(.cb(size: 16, weight: .bold))
                        .foregroundStyle(CBColors.fg)
                    Text(planSubtitle(s))
                        .font(.cb(size: 12))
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
            .padding(.vertical, 16)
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
