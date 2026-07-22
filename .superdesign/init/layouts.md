# Collabute Mobile layouts

## App shell

Source: `App/RootView.swift`.

The signed-in render branch is a native iOS 26 `TabView` with five visible items. Four are destinations and the middle Record item is an action that presents `RecordingScreen` full screen, then restores the previous tab.

```swift
TabView(selection: $selection) {
    Tab("Collabute", systemImage: "sparkles", value: AppTab.chat) {
        ChatHomeScreen(session: chatHomeSession)
    }
    Tab("Meetings", systemImage: "waveform", value: AppTab.meetings) {
        MeetingsScreen(...)
    }
    Tab(value: AppTab.record) {
        Color.clear
    } label: {
        Label { Text("Record") } icon: {
            Image(systemName: "record.circle.fill")
        }
    }
    Tab("Tasks", systemImage: "checkmark.circle", value: AppTab.tasks) {
        TasksScreen(...)
    }
    Tab("Profile", systemImage: "person.circle", value: AppTab.profile) {
        ProfileScreen(...)
    }
}
.tabBarMinimizeBehavior(.onScrollDown)
```

Authentication branches wrap the shell: signed out/signing in renders `LoginScreen`; session expiry keeps the shell visible under a blocking bottom overlay.

## Primary list layout

Meetings, Tasks, Chat, and Profile each own a `NavigationStack`. Their root is a dark full-screen background plus a vertically scrolling content column. A `BigHeader` provides the page identity. Search/settings/create actions are glass circles at the trailing edge. Feature rows are mostly borderless, separated by a 0.5 point hairline.

Meetings uses grouped sections with collapsible date headings and a prominent capture card. Tasks uses provider/status filters and task rows. Chat uses assistant messages plus a composer anchored near the bottom. Profile uses grouped settings rows.

## Detail layout

Meeting and task details hide the native navigation bar and build a custom top bar. Meeting detail is:

1. Back, share, and overflow glass controls.
2. Status, title, participant/time metadata.
3. Flat `Summary | Transcript | Tasks` text tabs with a blue underline.
4. Scrollable tab content.
5. A floating glass AI dock above the safe-area/tab region.

Task detail uses the same top-control language, followed by metadata and provider-aware actions.

## Modal layout

Search, scoped chat, settings subpages, and review flows use native sheets or nested `NavigationStack` presentations. Prefer detents, drag indicators, confirmation dialogs, alerts, context menus, and ShareLink instead of custom overlays when the system component fits.

## Safe areas and target frame

- Target: iPhone only, portrait, iOS 26+, 393 x 852 point review frame.
- Maintain the status-bar and Dynamic Island safe area.
- Leave at least 16 points horizontal page inset and 34 points bottom safe-area clearance.
