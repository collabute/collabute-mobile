import AppIntents
import Foundation

// Compiled into both the app and the widget extension: the Control Center
// control and the Live Activity's Stop button name these intents, and iOS runs
// them in the app's process (audio-recording and Live Activity intents), where
// the app has set `FlowIntentBridge`.

/// How the intents reach the app's Flow controller.
@MainActor
enum FlowIntentBridge {
    static var toggle: (@MainActor () async -> Void)?
    static var stop: (@MainActor () async -> Void)?

    /// The intent can arrive while the app is still launching in the background.
    static func waitForApp() async -> Bool {
        for _ in 0..<40 {
            if toggle != nil { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return toggle != nil
    }
}

struct FlowNotReadyError: LocalizedError {
    var errorDescription: String? { "Open Collabute once and sign in to use Flow." }
}

/// Start Flow, or stop it and copy what was said.
struct ToggleFlowIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Flow"
    static let description = IntentDescription(
        "Start or stop Flow dictation. The cleaned-up text is copied so you can paste it anywhere."
    )
    static let openAppWhenRun = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await FlowIntentBridge.waitForApp(), let toggle = FlowIntentBridge.toggle else {
            throw FlowNotReadyError()
        }
        await toggle()
        return .result()
    }
}

/// The Stop button on the Flow Live Activity.
struct StopFlowIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Flow"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await FlowIntentBridge.waitForApp(), let stop = FlowIntentBridge.stop else {
            throw FlowNotReadyError()
        }
        await stop()
        return .result()
    }
}
