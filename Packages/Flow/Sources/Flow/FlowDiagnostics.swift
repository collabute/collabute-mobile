import Foundation

/// A small rolling log of Flow's stages in the shared App Group container
/// (`flow-diagnostics.log`), written by the app and the widget extension, so a
/// failure on a phone can be read afterwards. It records stages, timings and
/// error codes, never what was said.
public enum FlowDiagnostics {
    private static let queue = DispatchQueue(label: "com.collabute.mobile.flow.diagnostics")
    private static let maxBytes = 64 * 1024

    private static var url: URL? {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.collabute.mobile")
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent("Library/Caches/flow-diagnostics.log")
    }

    public static func note(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: .now)) [\(ProcessInfo.processInfo.processName)] \(message)\n"
        // Synchronous, so the line survives if the process dies right after.
        FileHandle.standardError.write(Data("[flow-diagnostics] note: \(message) -> \(url?.path ?? "nil")\n".utf8))
        queue.sync {
            guard let url else {
                FileHandle.standardError.write(Data("[flow-diagnostics] no container URL\n".utf8))
                return
            }
            let data = Data(line.utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size > UInt64(maxBytes) {
                    try? handle.truncate(atOffset: 0)
                }
                try? handle.write(contentsOf: data)
            } else {
                do {
                    try data.write(to: url)
                } catch {
                    FileHandle.standardError.write(Data("[flow-diagnostics] write failed at \(url.path): \(error)\n".utf8))
                }
            }
        }
    }
}
