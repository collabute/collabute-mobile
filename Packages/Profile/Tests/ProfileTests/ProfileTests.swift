import Foundation
import Testing
import Auth
@testable import Profile

@Suite("Settings preferences")
@MainActor
struct SettingsPrefsTests {
    private func freshDefaults() -> UserDefaults {
        let name = "SettingsPrefsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Renaming a key would silently reset everyone's choice.
    @Test func storageKeysNeverChange() {
        #expect(SettingsPrefs.Key.allCases.map(\.rawValue).sorted() == [
            "accentHex", "notifAssigned", "notifAutojoin", "notifDue", "notifMention",
            "notifSummary", "notifUpcoming", "quietEnabled", "quietEndMinutes",
            "quietStartMinutes", "theme",
        ])
    }

    @Test func defaultsOnFirstLaunch() {
        let prefs = SettingsPrefs(defaults: freshDefaults())
        #expect(prefs.theme == .dark)
        #expect(prefs.accentHex == "B4A5F5")
        #expect(prefs.notifUpcoming)
        #expect(prefs.quietEnabled)
        #expect(prefs.quietStartMinutes == 22 * 60)
        #expect(prefs.quietEndMinutes == 7 * 60)
        #expect(prefs.dynamicType)
        #expect(prefs.autoTranscribe)
        #expect(prefs.hiFi == false)
    }

    @Test func choicesSurviveRelaunch() {
        let defaults = freshDefaults()
        let prefs = SettingsPrefs(defaults: defaults)
        prefs.theme = .light
        prefs.accentHex = "86D6A8"
        prefs.notifUpcoming = false
        prefs.quietStartMinutes = 23 * 60 + 30

        let relaunched = SettingsPrefs(defaults: defaults)
        #expect(relaunched.theme == .light)
        #expect(relaunched.accentHex == "86D6A8")
        #expect(relaunched.notifUpcoming == false)
        #expect(relaunched.quietStartMinutes == 23 * 60 + 30)
    }

    @Test func migrationDropsRetiredSettingsOnce() {
        let defaults = freshDefaults()
        defaults.set(false, forKey: "dynamicType")
        defaults.set(true, forKey: "hiFi")
        defaults.set(false, forKey: "autoTranscribe")
        defaults.set("light", forKey: "theme")

        let prefs = SettingsPrefs(defaults: defaults)

        #expect(defaults.object(forKey: "dynamicType") == nil)
        #expect(defaults.object(forKey: "hiFi") == nil)
        #expect(defaults.object(forKey: "autoTranscribe") == nil)
        #expect(defaults.integer(forKey: SettingsPrefs.schemaVersionKey) == SettingsPrefs.schemaVersion)
        #expect(prefs.theme == .light)
        #expect(prefs.dynamicType)
        #expect(prefs.hiFi == false)
    }

    @Test func malformedStoredValuesFallBack() {
        let defaults = freshDefaults()
        defaults.set("not-a-color", forKey: "accentHex")
        defaults.set(5000, forKey: "quietStartMinutes")
        defaults.set(-30, forKey: "quietEndMinutes")
        let prefs = SettingsPrefs(defaults: defaults)
        #expect(prefs.accentHex == "B4A5F5")
        #expect(prefs.quietStartMinutes == 5000 % 1440)
        #expect(prefs.quietEndMinutes == 1410)
    }

    private func time(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: hour, minute: minute))!
    }

    @Test func quietHoursWrapPastMidnight() {
        let prefs = SettingsPrefs(defaults: freshDefaults())
        prefs.quietStartMinutes = 22 * 60
        prefs.quietEndMinutes = 7 * 60
        #expect(prefs.isQuietHour(time(23, 0)))
        #expect(prefs.isQuietHour(time(3, 0)))
        #expect(prefs.isQuietHour(time(7, 0)) == false)
        #expect(prefs.isQuietHour(time(12, 0)) == false)
        #expect(prefs.isQuietHour(time(22, 0)))
    }

    @Test func quietHoursWithinOneDay() {
        let prefs = SettingsPrefs(defaults: freshDefaults())
        prefs.quietStartMinutes = 13 * 60
        prefs.quietEndMinutes = 14 * 60
        #expect(prefs.isQuietHour(time(13, 30)))
        #expect(prefs.isQuietHour(time(14, 0)) == false)
        #expect(prefs.isQuietHour(time(12, 59)) == false)
    }

    @Test func quietHoursOff() {
        let prefs = SettingsPrefs(defaults: freshDefaults())
        prefs.quietEnabled = false
        prefs.quietStartMinutes = 0
        prefs.quietEndMinutes = 1439
        #expect(prefs.isQuietHour(time(12, 0)) == false)
    }
}

@Suite("Settings cache owner")
@MainActor
struct SettingsCacheOwnerTests {
    @Test func teammatesInOneWorkspaceGetSeparateCaches() {
        let a = AuthUser(id: "u1", email: "a@example.com", organizationId: "org")
        let b = AuthUser(id: "u2", email: "b@example.com", organizationId: "org")
        let ownerA = ProfileScreen.cacheOwner(for: .signedIn(a))
        let ownerB = ProfileScreen.cacheOwner(for: .signedIn(b))
        #expect(ownerA != nil)
        #expect(ownerA != ownerB)
        #expect(ProfileScreen.cacheOwner(for: .sessionExpired(a)) == ownerA)
    }

    @Test func signedOutHasNoCache() {
        #expect(ProfileScreen.cacheOwner(for: .signedOut) == nil)
        #expect(ProfileScreen.cacheOwner(for: .signingIn) == nil)
        #expect(ProfileScreen.cacheOwner(for: .restoring) == nil)
    }
}
