import Foundation
import Synchronization

/// Per-account snapshots of a screen's last data (the meetings list), kept
/// as files in Caches so the screen can show something at once. Encoding,
/// decoding and disk access run on one background queue, in the order they
/// were asked for, never on the main thread.
public enum LocalSnapshotCache {
    private struct Entry<Value: Codable>: Codable {
        let savedAt: Date
        let owner: String
        let value: Value
    }

    private static let queue = DispatchQueue(label: "com.collabute.mobile.snapshot-cache", qos: .utility)
    private static let directory = URL.cachesDirectory.appending(path: "Snapshots", directoryHint: .isDirectory)
    private static let clears = Mutex<[String: Int]>([:])
    /// Snapshots used to live in UserDefaults, which loads them at launch
    /// and rewrites them with every other preference.
    private static let legacyDefaultsPrefix = "com.collabute.mobile.snapshot-cache."

    public static func load<Value: Codable & Sendable>(
        _ type: Value.Type = Value.self,
        key: String,
        owner: String?
    ) async -> Value? {
        guard let owner else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                guard let data = try? Data(contentsOf: fileURL(key)) else {
                    UserDefaults.standard.removeObject(forKey: legacyDefaultsPrefix + key)
                    continuation.resume(returning: nil)
                    return
                }
                guard let entry = try? JSONDecoder().decode(Entry<Value>.self, from: data), entry.owner == owner else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: entry.value)
            }
        }
    }

    public static func save<Value: Codable & Sendable>(_ value: Value, key: String, owner: String?) {
        guard let owner else { return }
        queue.async {
            guard let data = try? JSONEncoder().encode(Entry(savedAt: Date(), owner: owner, value: value)) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: fileURL(key), options: .atomic)
        }
    }

    /// Deletes the snapshots once any save already asked for is written.
    public static func clear(keys: [String]) {
        clears.withLock { counts in
            for key in keys { counts[key, default: 0] += 1 }
        }
        queue.sync {
            for key in keys {
                try? FileManager.default.removeItem(at: fileURL(key))
                UserDefaults.standard.removeObject(forKey: legacyDefaultsPrefix + key)
            }
        }
    }

    /// Goes up with every `clear` of `key`, so a screen still showing what it
    /// loaded earlier can tell the saved copy was dropped (a sign-out)
    /// without reading it back.
    public static func clearCount(key: String) -> Int {
        clears.withLock { $0[key, default: 0] }
    }

    private static func fileURL(_ key: String) -> URL {
        directory.appending(path: key + ".json", directoryHint: .notDirectory)
    }
}
