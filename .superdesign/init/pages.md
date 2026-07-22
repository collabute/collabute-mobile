# Collabute Mobile page dependency map

## App shell

- `App/RootView.swift`
  - Auth: `LoginScreen`, `SessionExpiredSheet`
  - Chat: `ChatHomeScreen`
  - Meetings: `MeetingsScreen`, `RecordingScreen`
  - Tasks: `TasksScreen`
  - Profile: `ProfileScreen`
  - Realtime state: `CBNotificationCenter`
  - Shared visual dependencies: `CBTokens`, `CBMotion`

## Collabute chat

- `Packages/Chat/Sources/Chat/ChatHomeScreen.swift`
  - `MessageBubble.swift`
  - `Composer.swift`
  - `ScopedChatSheet.swift` for scoped variants
  - `MDText.swift`
  - `KeyboardDismiss.swift`
  - `BigHeader`, `GlassPillButton`, `GlassSurface`, `Chip`

Actual root branch: a `NavigationStack` with custom header, vertically scrolling messages or assistant empty state/suggestions, and bottom composer. History is currently only in-memory.

## Meetings list

- `Packages/Meetings/Sources/Meetings/MeetingsScreen.swift`
  - `MeetingModels.swift`
  - `MeetingsStore.swift`
  - `MeetingDetailScreen.swift`
  - `RecordingScreen.swift`
  - `BigHeader`, `GlassPillButton`, `DateBadge`, `StatusDot`, `AvatarStack`

Actual loaded branch: `ScrollView` -> vertical page column -> `BigHeader` -> capture CTA -> refresh notice -> collapsible grouped meeting rows -> bottom spacer. Empty-loaded data deliberately renders the same shell.

## Meeting detail

- `Packages/Meetings/Sources/Meetings/MeetingDetailScreen.swift` (over 1000 lines; line-range relevant sections in design calls)
  - Header/top bar: roughly lines 210–325
  - Summary/transcript render: roughly lines 325–820
  - Tasks placeholder and AI dock: roughly lines 800–865
  - Loading/action states: roughly lines 865–1021
  - `ScopedChatSheet`, `GlassPillButton`, `GlassSurface`, `Avatar`, `StatusPuck`, `SkeletonBlock`

Actual branch depends on selected `Summary | Transcript | Tasks` tab. Transcript renders grouped turns. Tasks is currently a placeholder directing users to desktop.

## Tasks list and detail

- `Packages/Tasks/Sources/Tasks/TasksScreen.swift`
  - `TaskModels.swift`, `TasksStore.swift`
  - `TaskDetailScreen.swift`
  - `BigHeader`, `GlassPillButton`, `GlassSurface`, `Chip`
- `Packages/Tasks/Sources/Tasks/TaskDetailScreen.swift`
  - `ScopedChatSheet`

Actual list branch contains header/search/create, provider/status filters, and rows. The empty branch currently omits useful actions. Create controls are visible but not wired.

## Profile and settings

- `Packages/Profile/Sources/Profile/ProfileScreen.swift`
  - `SettingsPrimitives.swift`
  - `SettingsScreens.swift` (large multi-screen file; pass only the active screen section)
  - provider logo assets in `App/Resources/Assets.xcassets`
  - `GlassPillButton`, `Avatar`, shared tokens

Actual root branch is grouped identity/team/settings/billing rows in a custom navigation stack. Subscreens share `SettingsTopBar` and `SettingsGroup`.

## Recording

- `Packages/Meetings/Sources/Meetings/RecordingScreen.swift`
  - `WaveformVisualizer.swift`
  - `RecordingSession.swift` for state only
  - `GlassPillButton`, status and motion tokens

Actual branch centers live elapsed time/waveform/transcript state with pause/finish actions and interruption/error notices.

## New surfaces required for parity

- Inbox list/detail/read state.
- Task create and suggestion-review flow.
- Chat history plus typed tool-result/confirmation cards.
- Meeting smart actions and server-backed share flow.
- Calendar/briefing Today surface.
- Outlook, Teams, and iMessage integration setup.

These must reuse the current app shell and primitives, preserve native patterns, and introduce honest loading/error/offline states.
