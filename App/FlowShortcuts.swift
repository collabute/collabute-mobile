import AppIntents

/// Puts Flow in Shortcuts, Spotlight and Siri, and in the Action Button's
/// Shortcut list, with no setup.
struct CollabuteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleFlowIntent(),
            phrases: [
                "Start Flow in \(.applicationName)",
                "Flow in \(.applicationName)",
                "Dictate with \(.applicationName)",
            ],
            shortTitle: "Flow",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: DictateFlowIntent(),
            phrases: [
                "Dictate text with \(.applicationName)",
            ],
            shortTitle: "Dictate with Flow",
            systemImageName: "text.bubble"
        )
        AppShortcut(
            intent: TalkToObveeIntent(),
            phrases: [
                "Talk to \(.applicationName)",
                "Talk to Obvee in \(.applicationName)",
                "Ask Obvee in \(.applicationName)",
                "Obvee in \(.applicationName)",
            ],
            shortTitle: "Talk to Obvee",
            systemImageName: "bubble.left.and.text.bubble.right"
        )
    }
}
