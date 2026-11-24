# Collabute iOS

Native SwiftUI client for Collabute on iPhone (iOS 26+, Swift 6 with strict concurrency). It covers
the parts of the desktop app that make sense on a phone: meetings (record, transcribe, summaries,
sharing), the AI chat, Obvee the voice assistant, Flow dictation, routines, and profile and
workspace settings.

## Requirements

- Xcode 27.2 with the iOS 27.2 simulator runtime (the app still deploys to iOS 26). CI runs Xcode 27.2 on
  GitHub's `xcode-27` image.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.48 (`brew install xcodegen`, or
  `scripts/install-xcodegen.sh` for the pinned, checksum-verified copy CI uses).

## Getting started

```bash
scripts/bootstrap.sh          # xcodegen generate + pin Swift packages from Config/Package.resolved
open CollabuteMobile.xcodeproj
```

`project.yml` is the source of truth; `CollabuteMobile.xcodeproj` is generated and git-ignored. Re-run
`scripts/bootstrap.sh` after changing `project.yml` or adding or removing files in `App/`, `Shared/` or
`Widgets/` (package sources are picked up automatically). XcodeGen also rewrites
`App/Resources/Info.plist`, `Widgets/Info.plist` and both entitlements files from `project.yml`, so edit
keys there, not in the plists.

Don't build with `CODE_SIGNING_ALLOWED=NO`. Simulator builds are ad-hoc signed and that signature carries
the entitlements; without it, saving the session fails with Keychain error -34018.

Debug builds only: launch with `CB_DEV_FAKE_SESSION=1` (and `CB_DEV_INITIAL_TAB=0…3`) to see the signed-in
screens without logging in. None of the `CB_DEV_*` hooks exist in Staging or Release builds.

## Tests

```bash
scripts/test.sh
```

Builds the app for the simulator, then runs `xcodebuild test` for every package that has a
`Packages/<Pkg>/Tests` directory (Swift Testing). Package tests resolve from `Config/Package.resolved` and
reuse the app build's package checkouts, so they never re-resolve or fetch on their own. It picks the newest
iPhone simulator unless `DESTINATION` is set, and keeps going after a failure so one run reports every broken
package. The GitHub workflow `.github/workflows/ios.yml` runs the same script on every pull request.

## Repository layout

| Path | Purpose |
|---|---|
| `App/` | App target: entry point, root tab view, App Shortcuts, Activity screen |
| `App/Resources/` | Info.plist, entitlements, asset catalog, privacy manifest, the signed Flow to Clipboard and Talk to Obvee shortcuts |
| `Shared/` | App Intents compiled into both the app and the widget extension |
| `Widgets/` | Widget extension: Flow and Obvee Control Center controls and the Live Activity |
| `Packages/DesignSystem` | Tokens, fonts, landscapes and glass components |
| `Packages/Networking` | `APIClient`, environment URLs, errors, snapshot cache |
| `Packages/Auth` | WorkOS login over PKCE, Keychain tokens, session refresh |
| `Packages/Realtime` | Socket.IO events, push registration, in-app notifications, Inbox and agent jobs |
| `Packages/Audio` | Meeting audio capture and streaming to the meeting service |
| `Packages/Meetings` | Meetings list, detail, transcript, sharing, recording, upcoming calendar events |
| `Packages/Chat` | AI chat home and per-meeting chat |
| `Packages/Flow`, `Packages/FlowShared` | Flow dictation and the Live Activity types shared with the widget |
| `Packages/Obvee` | Obvee, the realtime voice assistant |
| `Packages/Routines` | Scheduled agent routines |
| `Packages/Profile` | Profile, settings, connectors, team and billing status |
| `Config/` | Per-configuration xcconfigs and the committed `Package.resolved` |
| `scripts/` | `bootstrap.sh`, `test.sh`, `install-xcodegen.sh` |
| `ci_scripts/` | Xcode Cloud post-clone hook (generates the project) |
| `docs/` | App Store submission runbook |
| `Design/reference/` | Early reference renderings (historical) |

## Configurations and backends

The gateway proxies Socket.IO (`/socket.io`, namespace `/ws`) to the meeting service, so REST and the
socket share one host.

| Configuration | Backend | Used by |
|---|---|---|
| Debug | `http://localhost:8080` | `CollabuteMobile` scheme run/test |
| Staging | `https://api-dev.collabute.ai` | `CollabuteMobile` scheme archive (internal TestFlight) |
| Release | `https://api.collabute.ai` | `CollabuteMobile Production` scheme archive (App Store) |

A build phase fails Staging and Release builds whose URLs aren't https/wss, and Release builds that point
at a dev, staging or localhost host. Debug-only behaviour stays behind `#if DEBUG`, which Staging and
Release don't define.

## Dependencies

Remote packages: socket.io-client-swift and its dependency Starscream. Versions are pinned in
`Config/Package.resolved`; Xcode Cloud and CI build with automatic resolution disabled, so a dependency
change needs the lockfile updated:

```bash
scripts/bootstrap.sh --update-lock   # re-resolves and rewrites Config/Package.resolved
```

## Releasing

Versioning lives in `project.yml` (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`) and applies to the app
and the widget together. See [docs/APP_STORE_SUBMISSION.md](docs/APP_STORE_SUBMISSION.md) for signing,
archiving, upload, App Store Connect metadata and review notes.
