import Foundation

/// The intents' side of Flow's diagnostics log (same file as the app's
/// `FlowDiagnostics`), so we can see which process received a press.
enum FlowIntentLog {
    static func note(_ message: String) {
        guard let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.collabute.mobile"
        ) else { return }
        let url = base.appendingPathComponent("Library/Caches/flow-diagnostics.log")
        let line = "\(ISO8601DateFormatter().string(from: .now)) [\(ProcessInfo.processInfo.processName)] \(message)\n"
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size > 64 * 1024 {
                try? handle.truncate(atOffset: 0)
            }
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
