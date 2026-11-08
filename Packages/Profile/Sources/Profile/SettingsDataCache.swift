import Foundation

enum SettingsDataCacheKey: String {
    case teamMembers = "profile.teamMembers"
    case integrationsStatus = "profile.integrationsStatus"
    case billing = "profile.billing"
}

struct CachedBillingSettings: Codable, Sendable {
    let status: BillingStatusResponse
    let entitlement: BillingEntitlementResponse?
}

public enum SettingsDataCache {
    static let defaultMaxAge: TimeInterval = 15 * 60

    private struct Entry<Value: Codable>: Codable {
        let savedAt: Date
        let owner: String
        let value: Value
    }

    private static let namespace = "com.collabute.mobile.settings-cache."
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    static func load<Value: Codable>(
        _ key: SettingsDataCacheKey,
        owner: String?,
        as type: Value.Type = Value.self
    ) -> Value? {
        guard let owner else { return nil }
        guard let data = UserDefaults.standard.data(forKey: storageKey(key)),
              let entry = try? decoder.decode(Entry<Value>.self, from: data) else {
            return nil
        }
        guard entry.owner == owner else { return nil }
        return entry.value
    }

    static func loadFresh<Value: Codable>(
        _ key: SettingsDataCacheKey,
        owner: String?,
        maxAge: TimeInterval = defaultMaxAge,
        as type: Value.Type = Value.self
    ) -> Value? {
        guard let owner else { return nil }
        guard let data = UserDefaults.standard.data(forKey: storageKey(key)),
              let entry = try? decoder.decode(Entry<Value>.self, from: data),
              entry.owner == owner,
              Date().timeIntervalSince(entry.savedAt) <= maxAge else {
            return nil
        }
        return entry.value
    }

    static func save<Value: Codable>(_ value: Value, for key: SettingsDataCacheKey, owner: String?) {
        guard let owner else { return }
        guard let data = try? encoder.encode(Entry(savedAt: Date(), owner: owner, value: value)) else { return }
        UserDefaults.standard.set(data, forKey: storageKey(key))
    }

    public static func clearAll() {
        for key in [SettingsDataCacheKey.teamMembers, .integrationsStatus, .billing] {
            UserDefaults.standard.removeObject(forKey: storageKey(key))
        }
    }

    private static func storageKey(_ key: SettingsDataCacheKey) -> String {
        namespace + key.rawValue
    }
}
