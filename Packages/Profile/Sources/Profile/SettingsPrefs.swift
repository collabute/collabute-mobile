import Foundation
import SwiftUI
import Observation
import DesignSystem

public enum AppTheme: String, CaseIterable, Sendable {
    case system, light, dark
    public var label: String {
        switch self {
        case .system: "System"
        case .light:  "Light"
        case .dark:   "Dark"
        }
    }
    public var description: String {
        switch self {
        case .system: "Match iOS"
        case .light:  "Bright and clear"
        case .dark:   "Dim and focused"
        }
    }
}

public enum AIModel: String, CaseIterable, Sendable {
    case sonnet = "Claude Sonnet 4.5"
    case opus   = "Claude Opus 4"
    case haiku  = "Claude Haiku 4.5"

    public var description: String {
        switch self {
        case .sonnet: "Balanced · best for most tasks"
        case .opus:   "Deepest reasoning · slower"
        case .haiku:  "Fast · on-device when possible"
        }
    }

    /// Stable identifier the backend uses to route to a specific provider.
    /// Display strings above are user-facing only.
    public var apiId: String {
        switch self {
        case .sonnet: "claude-sonnet-4-5"
        case .opus:   "claude-opus-4"
        case .haiku:  "claude-haiku-4-5"
        }
    }
}

public enum AITone: String, CaseIterable, Sendable {
    case professional = "Professional"
    case concise      = "Concise"
    case friendly     = "Friendly"
    case witty        = "Witty"

    /// Lowercase stable key for the backend system-prompt selector.
    public var apiId: String { rawValue.lowercased() }
}

/// Single observable store for all device-local user preferences.
///
/// Backed by `UserDefaults`. Every setter writes through synchronously so
/// state survives app restarts. A server-side preferences endpoint is on the
/// Phase 7 wishlist — when that lands, this class becomes the write-through
/// cache in front of it.
@Observable
@MainActor
public final class SettingsPrefs {

    // MARK: - Appearance
    public var theme: AppTheme {
        didSet { set(theme.rawValue, for: .theme) }
    }
    public var accentHex: String {
        didSet { set(accentHex, for: .accentHex) }
    }
    public var dynamicType: Bool {
        didSet { set(dynamicType, for: .dynamicType) }
    }
    public var increaseContrast: Bool {
        didSet { set(increaseContrast, for: .increaseContrast) }
    }

    // MARK: - Recording
    public var autoTranscribe: Bool  { didSet { set(autoTranscribe,  for: .autoTranscribe) } }
    public var diarize: Bool         { didSet { set(diarize,         for: .diarize) } }
    public var hiFi: Bool            { didSet { set(hiFi,            for: .hiFi) } }
    public var pillEnabled: Bool     { didSet { set(pillEnabled,     for: .pillEnabled) } }
    public var autoSummary: Bool     { didSet { set(autoSummary,     for: .autoSummary) } }
    public var extractActions: Bool  { didSet { set(extractActions,  for: .extractActions) } }
    public var pushTasks: Bool       { didSet { set(pushTasks,       for: .pushTasks) } }

    // MARK: - Notifications
    public var notifUpcoming: Bool   { didSet { set(notifUpcoming,   for: .notifUpcoming) } }
    public var notifAutojoin: Bool   { didSet { set(notifAutojoin,   for: .notifAutojoin) } }
    public var notifSummary: Bool    { didSet { set(notifSummary,    for: .notifSummary) } }
    public var notifMention: Bool    { didSet { set(notifMention,    for: .notifMention) } }
    public var notifAssigned: Bool   { didSet { set(notifAssigned,   for: .notifAssigned) } }
    public var notifDue: Bool        { didSet { set(notifDue,        for: .notifDue) } }
    public var quietEnabled: Bool    { didSet { set(quietEnabled,    for: .quietEnabled) } }

    // MARK: - AI
    public var aiModel: AIModel      { didSet { set(aiModel.rawValue, for: .aiModel) } }
    public var aiTone: AITone        { didSet { set(aiTone.rawValue, for: .aiTone) } }
    public var memEnabled: Bool      { didSet { set(memEnabled,      for: .memEnabled) } }
    public var aiConfirm: Bool       { didSet { set(aiConfirm,       for: .aiConfirm) } }
    public var aiShare: Bool         { didSet { set(aiShare,         for: .aiShare) } }

    // MARK: - Permissions (mirror only; source of truth = system)
    public var bgAudio: Bool         { didSet { set(bgAudio,         for: .bgAudio) } }
    public var siriHandoff: Bool     { didSet { set(siriHandoff,     for: .siriHandoff) } }

    // MARK: - Quiet hours window (minutes since midnight, [0, 1440))
    public var quietStartMinutes: Int { didSet { set(quietStartMinutes, for: .quietStartMinutes) } }
    public var quietEndMinutes: Int   { didSet { set(quietEndMinutes,   for: .quietEndMinutes) } }

    // MARK: - Derived helpers
    /// Accent color, parsed from `accentHex`. Falls back to the default blue
    /// if the stored value is malformed. Used by the app root's `.tint`.
    public var accentColor: Color {
        Color(hex: UInt32(accentHex, radix: 16) ?? 0x217CE5)
    }

    /// `nil` means "let iOS decide" (the `.system` theme); explicit schemes
    /// force light or dark. Feed into `.preferredColorScheme` at the root.
    public var preferredColorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    /// Returns true if `now` falls within the user's quiet-hours window.
    /// Handles windows that wrap past midnight (e.g. 22:00 → 07:00).
    public func isQuietHour(_ now: Date = Date()) -> Bool {
        guard quietEnabled else { return false }
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if quietStartMinutes <= quietEndMinutes {
            return nowMin >= quietStartMinutes && nowMin < quietEndMinutes
        } else {
            return nowMin >= quietStartMinutes || nowMin < quietEndMinutes
        }
    }

    public init() {
        let d = UserDefaults.standard
        // Appearance
        self.theme = AppTheme(rawValue: d.string(forKey: Key.theme.rawValue) ?? "") ?? .dark
        self.accentHex = d.string(forKey: Key.accentHex.rawValue) ?? "217CE5"
        self.dynamicType = d.object(forKey: Key.dynamicType.rawValue) as? Bool ?? true
        self.increaseContrast = d.bool(forKey: Key.increaseContrast.rawValue)

        // Recording
        self.autoTranscribe = d.object(forKey: Key.autoTranscribe.rawValue) as? Bool ?? true
        self.diarize        = d.object(forKey: Key.diarize.rawValue)        as? Bool ?? true
        self.hiFi           = d.bool(forKey: Key.hiFi.rawValue)
        self.pillEnabled    = d.object(forKey: Key.pillEnabled.rawValue)    as? Bool ?? true
        self.autoSummary    = d.object(forKey: Key.autoSummary.rawValue)    as? Bool ?? true
        self.extractActions = d.object(forKey: Key.extractActions.rawValue) as? Bool ?? true
        self.pushTasks      = d.object(forKey: Key.pushTasks.rawValue)      as? Bool ?? true

        // Notifications
        self.notifUpcoming  = d.object(forKey: Key.notifUpcoming.rawValue)  as? Bool ?? true
        self.notifAutojoin  = d.object(forKey: Key.notifAutojoin.rawValue)  as? Bool ?? true
        self.notifSummary   = d.object(forKey: Key.notifSummary.rawValue)   as? Bool ?? true
        self.notifMention   = d.object(forKey: Key.notifMention.rawValue)   as? Bool ?? true
        self.notifAssigned  = d.object(forKey: Key.notifAssigned.rawValue)  as? Bool ?? true
        self.notifDue       = d.bool(forKey: Key.notifDue.rawValue)
        self.quietEnabled   = d.object(forKey: Key.quietEnabled.rawValue)   as? Bool ?? true

        // AI
        self.aiModel    = AIModel(rawValue: d.string(forKey: Key.aiModel.rawValue) ?? "") ?? .sonnet
        self.aiTone     = AITone(rawValue: d.string(forKey: Key.aiTone.rawValue) ?? "") ?? .concise
        self.memEnabled = d.object(forKey: Key.memEnabled.rawValue) as? Bool ?? true
        self.aiConfirm  = d.object(forKey: Key.aiConfirm.rawValue)  as? Bool ?? true
        self.aiShare    = d.bool(forKey: Key.aiShare.rawValue)

        // Permissions mirror
        self.bgAudio     = d.bool(forKey: Key.bgAudio.rawValue)
        self.siriHandoff = d.bool(forKey: Key.siriHandoff.rawValue)

        // Quiet hours default: 10:00 PM → 7:00 AM
        self.quietStartMinutes = d.object(forKey: Key.quietStartMinutes.rawValue) as? Int ?? (22 * 60)
        self.quietEndMinutes   = d.object(forKey: Key.quietEndMinutes.rawValue)   as? Int ?? (7 * 60)
    }

    // MARK: - Persistence plumbing

    private enum Key: String {
        case theme, accentHex, dynamicType, increaseContrast
        case autoTranscribe, diarize, hiFi, pillEnabled
        case autoSummary, extractActions, pushTasks
        case notifUpcoming, notifAutojoin, notifSummary
        case notifMention, notifAssigned, notifDue, quietEnabled
        case aiModel, aiTone, memEnabled, aiConfirm, aiShare
        case bgAudio, siriHandoff
        case quietStartMinutes, quietEndMinutes
    }

    private func set(_ value: Any?, for key: Key) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }
}
