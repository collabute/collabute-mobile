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

/// Single observable store for all device-local user preferences.
///
/// Backed by `UserDefaults`. Every setter writes through synchronously so
/// state survives app restarts. Storage keys are spelled out and must never
/// change: a renamed key silently resets the user's choice.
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

    /// Text size always follows iOS (Settings › Accessibility › Display &
    /// Text Size). The in-app switch that could pin the app to one size was
    /// removed; this stays for the app root's `.dynamicTypeSize` call.
    public var dynamicType: Bool { true }
    /// Contrast follows the iOS Increase Contrast setting.
    public var increaseContrast: Bool { false }

    // MARK: - Recording
    // Fixed values the recorder is built with. The switches that changed them
    // were removed: turning transcription off lost the recording, 48 kHz broke
    // live transcription (the service listens at 16 kHz), and the service
    // ignores the diarization flag and the end-of-meeting options.
    public var autoTranscribe: Bool { true }
    public var diarize: Bool { true }
    public var hiFi: Bool { false }
    public var autoSummary: Bool { true }
    public var extractActions: Bool { true }
    public var pushTasks: Bool { true }

    // MARK: - Notifications
    public var notifUpcoming: Bool   { didSet { set(notifUpcoming,   for: .notifUpcoming) } }
    public var notifAutojoin: Bool   { didSet { set(notifAutojoin,   for: .notifAutojoin) } }
    public var notifSummary: Bool    { didSet { set(notifSummary,    for: .notifSummary) } }
    public var notifMention: Bool    { didSet { set(notifMention,    for: .notifMention) } }
    public var notifAssigned: Bool   { didSet { set(notifAssigned,   for: .notifAssigned) } }
    public var notifDue: Bool        { didSet { set(notifDue,        for: .notifDue) } }
    public var quietEnabled: Bool    { didSet { set(quietEnabled,    for: .quietEnabled) } }

    // MARK: - Quiet hours window (minutes since midnight, [0, 1440))
    public var quietStartMinutes: Int { didSet { set(Self.clampMinutes(quietStartMinutes), for: .quietStartMinutes) } }
    public var quietEndMinutes: Int   { didSet { set(Self.clampMinutes(quietEndMinutes),   for: .quietEndMinutes) } }

    // MARK: - Derived helpers
    /// Accent color, parsed from `accentHex`. Falls back to the default lavender
    /// if the stored value is malformed. Used by the app root's `.tint`.
    public var accentColor: Color {
        Color(hex: UInt32(accentHex, radix: 16) ?? 0xB4A5F5)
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

    private let defaults: UserDefaults

    public convenience init() {
        self.init(defaults: .standard)
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        Self.migrate(defaults)
        let d = defaults
        // Appearance
        self.theme = AppTheme(rawValue: d.string(forKey: Key.theme.rawValue) ?? "") ?? .dark
        let accent = d.string(forKey: Key.accentHex.rawValue) ?? ""
        self.accentHex = UInt32(accent, radix: 16) == nil ? "B4A5F5" : accent

        // Notifications
        self.notifUpcoming  = d.object(forKey: Key.notifUpcoming.rawValue)  as? Bool ?? true
        self.notifAutojoin  = d.object(forKey: Key.notifAutojoin.rawValue)  as? Bool ?? true
        self.notifSummary   = d.object(forKey: Key.notifSummary.rawValue)   as? Bool ?? true
        self.notifMention   = d.object(forKey: Key.notifMention.rawValue)   as? Bool ?? true
        self.notifAssigned  = d.object(forKey: Key.notifAssigned.rawValue)  as? Bool ?? true
        self.notifDue       = d.bool(forKey: Key.notifDue.rawValue)
        self.quietEnabled   = d.object(forKey: Key.quietEnabled.rawValue)   as? Bool ?? true

        // Quiet hours default: 10:00 PM → 7:00 AM
        self.quietStartMinutes = Self.clampMinutes(d.object(forKey: Key.quietStartMinutes.rawValue) as? Int ?? (22 * 60))
        self.quietEndMinutes   = Self.clampMinutes(d.object(forKey: Key.quietEndMinutes.rawValue)   as? Int ?? (7 * 60))
    }

    // MARK: - Persistence plumbing

    /// Raw values are the UserDefaults keys used since the first release.
    enum Key: String, CaseIterable {
        case theme = "theme"
        case accentHex = "accentHex"
        case notifUpcoming = "notifUpcoming"
        case notifAutojoin = "notifAutojoin"
        case notifSummary = "notifSummary"
        case notifMention = "notifMention"
        case notifAssigned = "notifAssigned"
        case notifDue = "notifDue"
        case quietEnabled = "quietEnabled"
        case quietStartMinutes = "quietStartMinutes"
        case quietEndMinutes = "quietEndMinutes"
    }

    static let schemaVersionKey = "settingsPrefs.schemaVersion"
    static let schemaVersion = 1

    /// Keys of settings that no longer exist. Version 1 drops them so an old
    /// choice (Dynamic Type off, 48 kHz, transcription off) can't linger.
    static let retiredKeys = [
        "dynamicType", "increaseContrast",
        "autoTranscribe", "diarize", "hiFi", "pillEnabled",
        "autoSummary", "extractActions", "pushTasks",
        "bgAudio", "siriHandoff",
    ]

    static func migrate(_ defaults: UserDefaults) {
        let version = defaults.integer(forKey: schemaVersionKey)
        guard version < schemaVersion else { return }
        for key in retiredKeys { defaults.removeObject(forKey: key) }
        defaults.set(schemaVersion, forKey: schemaVersionKey)
    }

    static func clampMinutes(_ value: Int) -> Int {
        ((value % 1440) + 1440) % 1440
    }

    private func set(_ value: Any?, for key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }
}
