# Collabute Mobile route map

The app uses typed SwiftUI navigation state rather than URL-style internal routes.

| Destination | Entry source | Rendered screen | Current nested destinations |
| --- | --- | --- | --- |
| Signed out | auth state | `LoginScreen` | Browser OAuth callback |
| Collabute | tab 0 | `ChatHomeScreen` | Current-thread history sheet, options |
| Meetings | tab 1 | `MeetingsScreen` | Search sheet, `MeetingDetailScreen`, `RecordingScreen` |
| Record | center tab action | `RecordingScreen` | Finish -> meeting detail placeholder |
| Tasks | tab 2 | `TasksScreen` | Search/create controls, `TaskDetailScreen` |
| Profile | tab 3 | `ProfileScreen` | Appearance, recording, notifications, integrations, permissions, members, billing |
| Meeting deep link | push/custom URL | intended `MeetingDetailScreen` | Requires tab switch and by-ID fallback fetch |
| Task deep link | push | intended `TaskDetailScreen` | Pending ID currently needs a route consumer |
| Inbox deep link | push/realtime | missing visible destination | New server-backed Inbox is required |
| External URL | push | missing route handling | Must validate and open safely |

## Proposed route ownership

All custom URL, universal-link, APNs, realtime notification, and in-app link targets should enter one typed app-navigation coordinator. It selects the owning tab, fetches a missing entity by ID, restores a nested path, and retains cold-launch destinations until auth and stores are ready.

New UI work should avoid adding more independent `pending...Id` variables inside feature stores.
