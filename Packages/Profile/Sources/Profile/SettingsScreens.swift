import SwiftUI
import DesignSystem
import Auth
import Networking
import UserNotifications

// MARK: - Appearance

struct AppearanceScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Environment(\.dismiss) private var dismiss

    private let accentSwatches: [(hex: String, name: String)] = [
        ("B4A5F5", "Lavender"), ("9CC4EE", "Sky"), ("86D6A8", "Mint"),
        ("F3B88A", "Peach"), ("F0A3BF", "Rose"), ("E6CF8F", "Sand"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Appearance") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Appearance", subtitle: "How Collabute looks on this device.")
                    themeSwatches
                    accentGroup
                    Color.clear.frame(height: 120)
                }
                .cbReadableWidth(CBLayout.formWidth)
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(mode.label) theme, \(mode.description)")
                .accessibilityAddTraits(prefs.theme == mode ? [.isButton, .isSelected] : .isButton)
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
        SettingsGroup(label: "Accent", footer: "Text size and contrast follow your iPhone's settings in Accessibility › Display & Text Size.") {
            HStack(spacing: 4) {
                ForEach(accentSwatches, id: \.hex) { swatch in
                    let hex = swatch.hex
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
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
                    .accessibilityLabel(swatch.name)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
        }
    }
}

// MARK: - Notifications

struct NotificationsSettingsScreen: View {
    @Bindable var prefs: SettingsPrefs
    @Bindable var permissions: PermissionsService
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
                            SettingsRow(systemImage: "exclamationmark.triangle", title: "Couldn't load", detail: loadError, action: { Task { await load() } }, trailing: {
                                Text("Retry").font(.cb(size: 13, weight: .semibold)).foregroundStyle(CBColors.accent)
                            })
                        } else {
                            SettingsRow(title: "Loading", detail: nil, trailing: { ProgressView().controlSize(.small) })
                        }
                    }
                    .padding(.bottom, CBSpacing.l)

                    SettingsGroup(
                        label: "On this iPhone",
                        footer: permissions.notifications == .denied
                            ? "Notifications are off for Collabute, so reminders can't show. Turn them on in iOS Settings."
                            : "A reminder two minutes before each meeting on your connected calendars, with a Record button."
                    ) {
                        toggleRow(title: "Meeting reminders", detail: "Before meetings on your calendar start", binding: $prefs.notifUpcoming)
                        if permissions.notifications == .denied {
                            SettingsRow(
                                systemImage: "bell.slash",
                                title: "Notifications are off",
                                detail: "Open iOS Settings",
                                action: { openSystemSettings() }
                            ) { SettingsChevron() }
                        } else if permissions.notifications == .notDetermined {
                            SettingsRow(
                                systemImage: "bell",
                                title: "Allow notifications",
                                detail: "Needed for reminders",
                                action: { Task { _ = await permissions.requestNotifications() } }
                            ) { SettingsChevron() }
                        }
                    }
                    .padding(.bottom, CBSpacing.l)

                    SettingsGroup(
                        label: "Quiet hours",
                        footer: "While you're using Collabute, its banners stay hidden during these hours; meeting reminders and mentions still show. To silence your whole iPhone, use a Focus in iOS Settings."
                    ) {
                        toggleRow(title: "Enabled", binding: $prefs.quietEnabled)
                        QuietHoursTimeRow(title: "From", minutes: $prefs.quietStartMinutes)
                        QuietHoursTimeRow(title: "To",   minutes: $prefs.quietEndMinutes)
                    }

                    Color.clear.frame(height: 120)
                }
                .cbReadableWidth(CBLayout.formWidth)
            }
            .refreshable { await load() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .onAppear { permissions.refresh() }
        .onChange(of: prefs.notifUpcoming) { _, on in
            guard !on else { return }
            Task { await Self.cancelMeetingReminders() }
        }
    }

    /// The reminders UpcomingStore scheduled (identifier prefix
    /// "meeting-start-"), cancelled at once when the switch goes off.
    private static func cancelMeetingReminders() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("meeting-start-") }
        center.removePendingNotificationRequests(withIdentifiers: ids)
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

    /// In the phone's own 12- or 24-hour format.
    private var displayString: String {
        dateBinding.wrappedValue.formatted(date: .omitted, time: .shortened)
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
                DatePicker(title, selection: dateBinding, displayedComponents: .hourAndMinute)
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

// MARK: - Permissions

struct PermissionsScreen: View {
    @Bindable var permissions: PermissionsService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsTopBar(title: "Permissions") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Permissions", subtitle: "Collabute needs these to record meetings and remind you before they start.")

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
                            detail: "Meeting reminders and summaries",
                            icon: "bell",
                            status: permissions.notifications,
                            action: { _ = await permissions.requestNotifications() }
                        )
                    }

                    Color.clear.frame(height: 120)
                }
                .cbReadableWidth(CBLayout.formWidth)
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
                Button { openSystemSettings() } label: {
                    Chip("Open Settings", tint: .record)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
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

}

@MainActor
func openSystemSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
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

// MARK: - Plan

/// The workspace's plan, read only. The app sells nothing and links to no
/// purchase (App Review 3.1.1); plans are changed outside the app.
struct BillingScreen: View {
    let teamAPI: TeamAPI
    let cacheOwner: String?
    @Environment(\.dismiss) private var dismiss
    @State private var status: BillingStatusResponse?
    @State private var entitlement: BillingEntitlementResponse?
    @State private var isLoading = false
    @State private var loadError: String?

    init(teamAPI: TeamAPI, initialTier: String? = nil, cacheOwner: String?) {
        self.teamAPI = teamAPI
        self.cacheOwner = cacheOwner
        if let cached = SettingsDataCache.load(.billing, owner: cacheOwner, as: CachedBillingSettings.self) {
            _status = State(initialValue: cached.status)
            _entitlement = State(initialValue: cached.entitlement)
        } else if let tier = initialTier, !tier.isEmpty {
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
            SettingsTopBar(title: "Plan") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageHeader("Plan", subtitle: "Your workspace's current plan.")

                    if let status {
                        planCard(status)
                        if let entitlement, status.currentTier == "free" {
                            usageGroup(entitlement)
                        }
                    } else if let loadError {
                        SettingsErrorCard(
                            title: "Couldn't load your plan",
                            message: loadError,
                            retry: { Task { await load() } }
                        )
                    } else if isLoading {
                        ProgressView()
                            .tint(CBColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                            .accessibilityLabel("Loading your plan")
                    }

                    Color.clear.frame(height: 120)
                }
                .cbReadableWidth(CBLayout.formWidth)
            }
            .refreshable { await load() }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(used) of \(limit) used")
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
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.displayTier)
                        .font(.cb(size: 16, weight: .bold))
                        .foregroundStyle(CBColors.fg)
                    Text(planSubtitle(s))
                        .font(.cb(size: 12))
                        .foregroundStyle(CBColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityElement(children: .combine)
        }
    }

    private func planSubtitle(_ s: BillingStatusResponse) -> String {
        var parts: [String] = []
        if let interval = s.displayInterval { parts.append(interval) }
        if let status = s.status { parts.append(status.replacingOccurrences(of: "_", with: " ").capitalized) }
        if let renew = s.currentPeriodEnd, s.subscribed {
            let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(renew))
                ?? (try? Date.ISO8601FormatStyle().parse(renew))
            parts.append("Renews \(date?.formatted(date: .abbreviated, time: .omitted) ?? String(renew.prefix(10)))")
        }
        return parts.isEmpty ? (s.subscribed ? "Paid plan" : "No paid plan") : parts.joined(separator: " · ")
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let statusTask: BillingStatusResponse = teamAPI.billingStatus()
        async let entitlementTask: BillingEntitlementResponse = teamAPI.billingEntitlement()
        do {
            let loadedStatus = try await statusTask
            // Entitlement is optional: older workspaces answer 404.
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
            if status == nil { loadError = userFacingMessage(for: error) }
        }
    }
}
