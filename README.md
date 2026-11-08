# Collabute iOS

Native SwiftUI port of the Collabute desktop app for iOS 26+.

## Requirements

- Xcode 26.4.1+ with the **iOS 26.4 platform** installed (Xcode → Settings → Components).
- [xcodegen](https://github.com/yonaskolb/XcodeGen) — `brew install xcodegen`.

## Getting started

```bash
xcodegen generate
open CollabuteMobile.xcodeproj
# Build+run on any iPhone 17 simulator
```

If you change `project.yml`, re-run `xcodegen generate`.

Don't build with `CODE_SIGNING_ALLOWED=NO`. Simulator builds are ad-hoc signed, and that signature carries the entitlements. Without it, saving the session fails with Keychain error -34018.

Debug builds only: launch with `CB_DEV_FAKE_SESSION=1` (and `CB_DEV_INITIAL_TAB=0…3`) to see the signed-in screens without logging in.

## Repository layout

| Path                       | Purpose                                                    |
|----------------------------|------------------------------------------------------------|
| `App/`                     | Application target — entry point + `RootView`              |
| `Packages/DesignSystem`    | Design tokens + reusable glass primitives with previews    |
| `Packages/Fixtures`        | Sample data mirroring `CB_MEETINGS_*`, `CB_TRANSCRIPT`, … |
| `Packages/Networking`      | API URL provider (Phase 1+ will add `APIClient`)           |
| `Packages/Audio`           | Audio capture + WS streaming (Phase 3)                    |
| `Packages/Auth`            | OAuth + Keychain tokens (Phase 1)                         |
| `Packages/Meetings`        | Meetings list + detail + recording (Phase 2 / 3)          |
| `Packages/Tasks`           | Tasks list + detail (Phase 4)                             |
| `Packages/Chat`            | AI chat home + meeting chat sheet (Phase 5)               |
| `Packages/Profile`         | Profile + settings + integrations (Phase 6)               |
| `Config/*.xcconfig`        | Debug (localhost) / Staging (DEV) / Release (production) backend URLs |
| `Design/reference/`        | Reference renderings from the JSX mockups (fill per-phase) |

## Backend URLs

The gateway proxies Socket.IO (`/socket.io`, namespace `/ws`) to the meeting service, so REST and WebSocket share one host.

Debug: `http://localhost:8080`.
Staging: `https://api-dev.collabute.ai` (DEV).
Release: `https://api.collabute.ai`.

Xcode archive workflows:

- `CollabuteMobile` archives with the `Staging` configuration for development/TestFlight builds against DEV.
- `CollabuteMobile Production` archives with the `Release` configuration for App Store production builds against `api.collabute.ai`.

## Status

The app code was restored from `82d3965` (2026-06-06) after `045a900` removed `Packages/` by accident. That commit's Inbox package was never pushed, so the Inbox sheet is not restored. Not built yet: Flow (dictation) and Obvee (voice assistant).
