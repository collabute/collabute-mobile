import AppIntents
import Foundation

/// Bridges Watch App Intents (Apple Watch Ultra Action Button, Smart Stack, Siri)
/// straight into the live Watch app controllers.
@MainActor
enum WatchIntentBridge {
    static var startFlow: (@MainActor () async -> Void)?
    static var startMeeting: (@MainActor () async -> Void)?
    static var startObvee: (@MainActor () async -> Void)?
}

struct WatchTalkToObveeIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Obvee"
    static let description = IntentDescription("Start a voice call with Obvee, your Collabute assistant.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        Task { @MainActor in
            await WatchIntentBridge.startObvee?()
        }
        return .result()
    }
}

struct WatchStartFlowIntent: AppIntent {
    static let title: LocalizedStringResource = "Dictate with Flow"
    static let description = IntentDescription("Transcribe your voice with Collabute Flow and copy the cleaned text to your clipboard.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        Task { @MainActor in
            await WatchIntentBridge.startFlow?()
        }
        return .result()
    }
}

struct WatchStartMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Meeting"
    static let description = IntentDescription("Start recording a meeting with live transcription and AI notes in Collabute.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        Task { @MainActor in
            await WatchIntentBridge.startMeeting?()
        }
        return .result()
    }
}

struct CollabuteWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WatchTalkToObveeIntent(),
            phrases: [
                "Talk to Obvee in \(.applicationName)",
                "Call Obvee in \(.applicationName)",
            ],
            shortTitle: "Talk to Obvee",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: WatchStartFlowIntent(),
            phrases: [
                "Dictate with \(.applicationName)",
                "Start Flow in \(.applicationName)",
            ],
            shortTitle: "Flow Dictation",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: WatchStartMeetingIntent(),
            phrases: [
                "Record meeting with \(.applicationName)",
                "Start meeting in \(.applicationName)",
            ],
            shortTitle: "Record Meeting",
            systemImageName: "record.circle.fill"
        )
    }
}
