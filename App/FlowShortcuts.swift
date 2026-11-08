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
    }
}
