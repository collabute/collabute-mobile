import Foundation

public enum CBEnvironment {
    /// Pulled from Info.plist `CBApiURL` (set via xcconfig `INFOPLIST_KEY_CBApiURL`).
    public static var apiURL: URL {
        parseURL(key: "CBApiURL")
    }

    /// Pulled from Info.plist `CBWsURL` (set via xcconfig `INFOPLIST_KEY_CBWsURL`).
    public static var wsURL: URL {
        parseURL(key: "CBWsURL")
    }

    /// Strict in Release — refuses to boot without a valid https URL so a broken
    /// xcconfig cannot silently ship cleartext or localhost traffic to real users.
    /// Debug allows http for local gateways.
    private static func parseURL(key: String) -> URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String
        guard let raw, let url = URL(string: raw), url.host?.isEmpty == false else {
            fatalError("\(key) missing or malformed in Info.plist")
        }
        #if DEBUG
        return url
        #else
        guard url.scheme == "https" || url.scheme == "wss" else {
            fatalError("\(key) must be https/wss in Release, got: \(raw)")
        }
        return url
        #endif
    }
}
