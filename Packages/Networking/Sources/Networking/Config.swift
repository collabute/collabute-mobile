import Foundation
import OSLog

public enum CBEnvironment {
    /// The production gateway. A Release build only falls back to it when its
    /// Info.plist value is unusable, which the Release build-phase guard in
    /// project.yml already rejects; the app must never crash over it.
    public static let productionURL = URL(string: "https://api.collabute.ai")!

    /// Pulled from Info.plist `CBApiURL` (set via xcconfig `COLLABUTE_API_URL`).
    public static let apiURL: URL = resolve(
        Bundle.main.object(forInfoDictionaryKey: "CBApiURL") as? String,
        allowedSecureSchemes: ["https"],
        allowInsecure: isDebugBuild
    )

    /// Pulled from Info.plist `CBWsURL` (set via xcconfig `COLLABUTE_WS_URL`).
    public static let wsURL: URL = resolve(
        Bundle.main.object(forInfoDictionaryKey: "CBWsURL") as? String,
        allowedSecureSchemes: ["https", "wss"],
        allowInsecure: isDebugBuild
    )

    #if DEBUG
    static let isDebugBuild = true
    #else
    static let isDebugBuild = false
    #endif

    /// Same rule as the Release build-phase guard: an absolute URL with a host,
    /// https for the API and https or wss for sockets. Debug builds may use
    /// http/ws for a local gateway. Anything else falls back to production.
    static func resolve(_ raw: String?, allowedSecureSchemes: Set<String>, allowInsecure: Bool) -> URL {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else {
            Logger(subsystem: "com.collabute.mobile", category: "Config")
                .fault("Gateway URL missing or malformed in Info.plist; using production")
            return productionURL
        }
        if allowedSecureSchemes.contains(scheme) { return url }
        if allowInsecure, scheme == "http" || scheme == "ws" { return url }
        Logger(subsystem: "com.collabute.mobile", category: "Config")
            .fault("Gateway URL scheme \(scheme, privacy: .public) not allowed; using production")
        return productionURL
    }
}
