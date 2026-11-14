import AppIntents
import Foundation

// Compiled into both the app and the widget extension: the Control Center
// control and the Live Activity's Stop button name these intents, and iOS runs
// them in the app's process (audio-recording and Live Activity intents), where
// the app has set `FlowIntentBridge`.

/// How the intents reach the app's Flow controller.
@MainActor
enum FlowIntentBridge {
    /// Copies the finished text the clipboard refused in the background.
    static var copy: (@MainActor () async -> Bool)?
    /// "Dictate with Flow": starts (or, while running, stops) a dictation and
    /// returns its text when done. `blocked`: iOS kept the mic from a
    /// background app.
    static var dictate: (@MainActor () async -> (blocked: Bool, text: String?))?
    /// Starts or stops Flow. Returns true when iOS blocked the microphone
    /// because the app was in the background.
    static var toggle: (@MainActor () async -> Bool)?
    static var stop: (@MainActor () async -> Void)?

    /// The intent can arrive while the app is still launching in the background;
    /// a cold launch gets up to 5 s.
    static func waitForApp() async -> Bool {
        for _ in 0..<100 {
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
///
/// Also a `LiveActivityIntent`: iOS runs those in the app's process even when
/// the control lives in the widget extension. As a plain `AudioRecordingIntent`
/// the Control Center / Action Button press ran in the extension, which has no
/// Flow controller.
struct ToggleFlowIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Flow"
    static let description = IntentDescription(
        "Start or stop Flow dictation. The cleaned-up text is copied so you can paste it anywhere."
    )
    /// Runs in the background; comes forward only if iOS won't give a
    /// background app the microphone.
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        FlowIntentLog.note("ToggleFlowIntent.perform, bridge ready: \(FlowIntentBridge.toggle != nil)")
        guard await FlowIntentBridge.waitForApp(), let toggle = FlowIntentBridge.toggle else {
            FlowIntentLog.note("ToggleFlowIntent: no app bridge in this process")
            throw FlowNotReadyError()
        }
        // Blocked in the background: one quick retry, and only then open the
        // app so the press still records.
        if await toggle() {
            FlowIntentLog.note("ToggleFlowIntent: mic blocked in background, retrying")
            try? await Task.sleep(for: .milliseconds(400))
            if await toggle() {
                FlowIntentLog.note("ToggleFlowIntent: still blocked, opening the app")
                try await continueInForeground(nil, alwaysConfirm: false)
                _ = await toggle()
            }
        }
        return .result()
    }
}

struct FlowDidNotCatchError: LocalizedError {
    var errorDescription: String? { "Flow didn't catch anything. Try again." }
}

/// For Shortcuts: "Dictate with Flow", then "Copy to Clipboard". iOS doesn't
/// let an app in the background write the clipboard, but Shortcuts may, so a
/// two-step shortcut on the Action Button copies without opening anything.
/// Runs until you go quiet; running it again stops at once. Returns the
/// cleaned-up text.
struct DictateFlowIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Dictate with Flow"
    static let description = IntentDescription(
        "Listens until you stop talking (run it again to stop sooner) and gives back the cleaned-up text. Follow it with Copy to Clipboard."
    )
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        FlowIntentLog.note("DictateFlowIntent.perform, bridge ready: \(FlowIntentBridge.dictate != nil)")
        guard await FlowIntentBridge.waitForApp(), let dictate = FlowIntentBridge.dictate else {
            throw FlowNotReadyError()
        }
        var outcome = await dictate()
        if outcome.blocked {
            try? await Task.sleep(for: .milliseconds(400))
            outcome = await dictate()
            if outcome.blocked {
                FlowIntentLog.note("DictateFlowIntent: still blocked, opening the app")
                try await continueInForeground(nil, alwaysConfirm: false)
                outcome = await dictate()
            }
        }
        guard let text = outcome.text, !text.isEmpty else { throw FlowDidNotCatchError() }
        return .result(value: text)
    }
}

/// The Copy button on the Flow Live Activity, when iOS kept the finished
/// text off the clipboard while the app was in the background.
struct CopyFlowIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Copy Flow text"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await FlowIntentBridge.waitForApp(), let copy = FlowIntentBridge.copy else {
            throw FlowNotReadyError()
        }
        let ok = await copy()
        FlowIntentLog.note("CopyFlowIntent: \(ok ? "copied" : "still blocked")")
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
        FlowIntentLog.note("StopFlowIntent.perform, bridge ready: \(FlowIntentBridge.stop != nil)")
        guard await FlowIntentBridge.waitForApp(), let stop = FlowIntentBridge.stop else {
            throw FlowNotReadyError()
        }
        await stop()
        return .result()
    }
}


// MARK: - Obvee

/// How the Obvee intents reach the app's Obvee session.
@MainActor
enum ObveeIntentBridge {
    /// Returns true when iOS blocked the microphone in the background.
    static var toggle: (@MainActor () async -> Bool)?
    static var stop: (@MainActor () async -> Void)?

    static func waitForApp() async -> Bool {
        for _ in 0..<100 {
            if toggle != nil { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return toggle != nil
    }
}

struct ObveeNotReadyError: LocalizedError {
    var errorDescription: String? { "Open Collabute once and sign in to talk to Obvee." }
}

/// Start talking to Obvee, or end the conversation. Runs in the app's process
/// (LiveActivityIntent), like ToggleFlowIntent.
struct TalkToObveeIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Talk to Obvee"
    static let description = IntentDescription("Start or end a voice conversation with Obvee, your Collabute assistant.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        FlowIntentLog.note("TalkToObveeIntent.perform, bridge ready: \(ObveeIntentBridge.toggle != nil)")
        guard await ObveeIntentBridge.waitForApp(), let toggle = ObveeIntentBridge.toggle else {
            throw ObveeNotReadyError()
        }
        if await toggle() {
            FlowIntentLog.note("TalkToObveeIntent: mic blocked in background, opening the app")
            try await continueInForeground(nil, alwaysConfirm: false)
            _ = await toggle()
        }
        return .result()
    }
}

/// The End button on Obvee's Live Activity.
struct EndObveeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End Obvee"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await ObveeIntentBridge.waitForApp(), let stop = ObveeIntentBridge.stop else {
            throw ObveeNotReadyError()
        }
        await stop()
        return .result()
    }
}
