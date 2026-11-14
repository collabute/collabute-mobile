# Collabute Mobile UI component inventory

This repository is a SwiftUI iPhone application. HTML drafts are review artifacts only; approved designs are implemented with SwiftUI and SF Symbols.

## Shared primitives

- `Packages/DesignSystem/Sources/DesignSystem/CBTokens.swift`: fixed color, spacing, radius, and typography tokens.
- `GlassPillButton.swift`: 38 point circular navigation/action control using native iOS 26 glass.
- `GlassSurface.swift`: rounded glass card with neutral, accent, or warm tint.
- `BigHeader.swift`: 32 point page title, optional subtitle, trailing circular actions.
- `Avatar.swift`: deterministic initials avatar and overlapping avatar stack.
- `StatusDot.swift` and `StatusPuck.swift`: meeting/status labels.
- `DateBadge.swift`: compact calendar-style date tile.
- `Chip.swift`: compact filter/status/action chip.
- `SkeletonBlock.swift`: pulsing loading placeholder.
- `CBAsyncActionButton.swift`: asynchronous action state and progress presentation.
- `SwitchKnob.swift`: custom compact switch styling.
- `CBMotion.swift`: shared interaction and transition timings.

## Feature-level components

- Meetings: `MeetingsScreen`, `MeetingRowView`, `MeetingDetailScreen`, `RecordingScreen`, `WaveformVisualizer`.
- Tasks: `TasksScreen`, `TaskRowView`, `TaskDetailScreen`.
- Chat: `ChatHomeScreen`, `ScopedChatSheet`, `MessageBubble`, `Composer`, `MDText`.
- Profile/settings: `ProfileScreen`, `SettingsRow`, `SettingsGroup`, `SettingsToggleRow`, `SettingsTopBar`, `PillActionButton`, `SettingsNoticeBanner`.
- Authentication: `LoginScreen`, `SessionExpiredSheet`.

## Composition conventions

- Page roots use `NavigationStack`, a `CBColors.bg` full-screen background, and usually hide the system navigation bar.
- Primary pages place `BigHeader` at the top of a vertical scroll view.
- Detail pages use a custom top row of `GlassPillButton` controls.
- Cards have almost no shadow, a 0.5 point low-opacity white border, continuous corners, and restrained tint.
- Long page content reserves roughly 100–120 points at the bottom for the system tab bar or AI dock.
- Empty, loading, stale-refresh, and error states live inside the same page shell so actions remain reachable.

## Accessibility constraints for new work

- Every icon-only action needs a meaningful accessibility label and 44 point effective hit target.
- Use semantic text styles or scaled metrics rather than adding more fixed-size body text.
- Respect Reduce Motion and Reduce Transparency in animations and glass effects.
- Preserve native VoiceOver order and native navigation dismissal behavior.
