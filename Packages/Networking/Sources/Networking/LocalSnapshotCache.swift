import Foundation

public enum LocalSnapshotCache {
    private struct Entry<Value: Codable>: Codable {
        let savedAt: Date
        let owner: String
        let value: Value
    }

    private static let namespace = "com.collabute.mobile.snapshot-cache."
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public static func load<Value: Codable>(
        _ type: Value.Type = Value.self,
        key: String,
        owner: String?
    ) -> Value? {
        guard let owner else { return nil }
        guard let data = UserDefaults.standard.data(forKey: storageKey(key)),
              let entry = try? decoder.decode(Entry<Value>.self, from: data),
              entry.owner == owner else {
            return nil
        }
        return entry.value
    }

    public static func save<Value: Codable>(_ value: Value, key: String, owner: String?) {
        guard let owner else { return }
        guard let data = try? encoder.encode(Entry(savedAt: Date(), owner: owner, value: value)) else { return }
        UserDefaults.standard.set(data, forKey: storageKey(key))
    }

    public static func clear(keys: [String]) {
        for key in keys {
            UserDefaults.standard.removeObject(forKey: storageKey(key))
        }
    }

    private static func storageKey(_ key: String) -> String {
        namespace + key
    }
}
