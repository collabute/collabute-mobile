# Extractable components

SuperDesign drafts may extract these shared layout-level components when needed.

| Component | Swift source | Useful draft props |
| --- | --- | --- |
| AppTabBar | `App/RootView.swift` | `activeItem`, `meetingBadge`, `taskBadge`, `inboxBadge` |
| BigHeader | `Packages/DesignSystem/Sources/DesignSystem/BigHeader.swift` | `title`, `subtitle`, `showSearch`, `showSettings` |
| GlassTopBar | meeting/task detail top-bar render branches | `title`, `showShare`, `showOverflow` |
| MeetingRow | `Packages/Meetings/Sources/Meetings/MeetingsScreen.swift` | dynamic title/status/time/count only |
| SettingsGroup | `Packages/Profile/Sources/Profile/SettingsPrimitives.swift` | group title and conditional badge only |

Do not extract atomic Button, Chip, Avatar, Divider, or Card primitives; keep those inline in drafts. Icons, labels, geometry, and visual styling are structural and should remain hardcoded. Dynamic props are limited to active state, visibility, navigation target, and counts.
