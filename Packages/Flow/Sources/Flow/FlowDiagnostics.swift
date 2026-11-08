import Foundation

/// A small rolling log of Flow's stages in the app's Documents folder
/// (`flow-diagnostics.log`), so a failure on a phone can be read afterwards.
/// It records stages, timings and error codes, never what was said.
public enum FlowDiagnostics {
    private static let queue = DispatchQueue(label: "com.collabute.mobile.flow.diagnostics")
    private static let maxBytes = 64 * 1024

    private static var url: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("flow-diagnostics.log")
    }

    public static func note(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: .now)) \(message)\n"
        queue.async {
            guard let url else { return }
            let data = Data(line.utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size > UInt64(maxBytes) {
                    try? handle.truncate(atOffset: 0)
                }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }
}
