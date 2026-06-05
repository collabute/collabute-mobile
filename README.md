# Collabute iOS

Native SwiftUI port of the Collabute desktop app for iOS 26+. Phase 0 scaffolding.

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
| `Config/*.xcconfig`        | Debug (localhost) / Staging (dev Railway) / Release (production) backend URLs |
| `Design/reference/`        | Reference renderings from the JSX mockups (fill per-phase) |

## Backend URLs

Debug: `http://localhost:8080` (gateway) + `http://localhost:3001` (meeting service).
Staging: `https://collabute-gateway-dev.up.railway.app` (gateway) + `https://collabute-meeting-service-dev.up.railway.app` (meeting service).
Release: production URLs — see `Config/Release.xcconfig`.

Xcode archive workflows:

- `CollabuteMobile` archives with the `Staging` configuration for development/TestFlight builds against the dev Railway backends.
- `CollabuteMobile Production` archives with the `Release` configuration for App Store production builds against `api.collabute.ai`.

## Phases

See `~/.claude/plans/go-ahead-and-start-merry-blum.md` for the full plan.

Currently: **Phase 0 complete** — design system + placeholder tabs wired end to end.
Next up: **Phase 1** — `ASWebAuthenticationSession` login + Keychain.
