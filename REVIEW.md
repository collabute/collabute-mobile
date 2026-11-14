# Collabute iOS — Code Review (historical, April 2026)

> **Historical.** This review describes the code as of 2026-04-21. Much of it has since been fixed or
> deleted: the MeetingsScreen compile break (S1), the Release URL and `aps-environment` issues (S4–S6), the
> shared Safari session (S11), and every Tasks and Fixtures item (those packages no longer exist). Line
> numbers no longer match. Don't act on a finding here without re-checking the current code. The live
> release checklist is [docs/APP_STORE_SUBMISSION.md](docs/APP_STORE_SUBMISSION.md).

**Date:** 2026-04-21 **Reviewer:** Claude **Scope:** All ~9k Swift lines under `App/` + 10 SPM packages (excluding vendored `.build/` dep sources). **Mode:** Findings only, no code changes.

---

## 1. Executive summary

Eight highest-impact risks, in rough landing order:

1. **`MeetingsScreen.swift` does not compile** — `content` computed property is missing the `.loaded` case, `else` branch, switch-close, and the computed-property close brace. File brace count is 79 open / 77 close. Any green build is coming from a build cache.
2. **OAuth callback delivers the access token (and refresh token) in the URL querystring.** Tokens land in OS URL logs, any proxy/CDN access logs, and SwiftUI `onOpenURL` call stacks. There is also no `state` nonce or PKCE verifier. This is the single biggest security redesign item in the codebase.
3. **Socket.IO auth is also token-in-querystring** on both `RealtimeEventsClient` and `AudioStreamClient`. Socket.IO `connect(withPayload:)` falls back to HTTP long-polling which places the token in the GET query — same leak class as #2.
4. **`CBEnvironment.apiURL` / `wsURL` force-unwrap a `URL(string:)` with an `http://localhost` fallback.** In Release, if the xcconfig placeholder (`Config/Release.xcconfig` — still has `TODO` comment) ships unreplaced or Info.plist is malformed, the app crashes or routes cleartext to localhost.
5. **`aps-environment = development`** pinned in `project.yml`. Any Release / TestFlight build will register with the APNs sandbox, silently breaking production push. Move to an xcconfig-driven value.
6. **`APIClient.request` logs full request URLs (including query) and the first 200 bytes of every response body at debug level** (`apiLog.debug` lines 109 and 129). Refresh and login endpoints ship access tokens in response bodies — so tokens land in OS unified logs.
7. **`PushService.unregister` forgets the APNs device token across process restarts**, so signing out after a relaunch silently leaves push delivery active for a signed-out device.
8. **Zero test targets.** `project.yml` has `testTargets: []`. Security-critical code (Keychain, JWT parsing, callback URL validation, `validatePathId`) has no automated coverage.

Positives worth noting: `validatePathId` exists and is called at every interpolated Meetings/Tasks path (Chat is the only gap — does its own inline version). `APIClient` is built on Swift 6 strict concurrency. Keychain uses `AfterFirstUnlockThisDeviceOnly` (the right class for background-fetching apps). The project is well-modularized (one package per feature, clean dependency graph).

---

## 2. Critical & high findings

Every row references an exact `file:line`. Severity: C = critical, H = high.

### 2a. Security

| # | file:line | Sev | Issue | Recommended fix |
|---|---|---|---|---|
| S1 | `Packages/Meetings/Sources/Meetings/MeetingsScreen.swift:67-89` | C | Does not compile. `if store.groups.isEmpty { switch … }` is missing `case .loaded`, switch-close, `else { list }`, and computed-property close. Brace count 79/77. | Insert `case .loaded: EmptyView()` (or route to list when the empty-but-loaded case is real) and add the missing three closing braces + `else { list }`. |
| S2 | `Packages/Auth/Sources/Auth/AuthService.swift:113-118`, `:95-100` | C | OAuth callback returns access + refresh tokens in URL query. No `state` nonce, no PKCE verifier. Tokens are logged by OS URL handlers, intermediate proxies, and `apiLog.debug`. | Switch the mobile OAuth contract to a one-time `code` param, then POST-exchange over TLS body. Generate a state nonce before `startWebAuth`; verify it in `handleCallback`. Add PKCE code verifier/challenge. |
| S3 | `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:82`, `Packages/Audio/Sources/Audio/AudioStreamClient.swift:86` | C | `socket.connect(withPayload: ["token": …])` becomes a query param in the polling upgrade path — leaks to proxy/CDN logs. | Pass the token via `SocketManager` config `.extraHeaders(["Authorization": "Bearer \(token)"])` and `forceWebsockets(true)`. Re-fetch token on every reconnect. |
| S4 | `Packages/Networking/Sources/Networking/Config.swift:5-13` | C | `URL(string: raw ?? "http://localhost:8080")!` force-unwraps; fallback is cleartext localhost; fires on malformed Info.plist. | `guard let url = URL(string: raw), url.scheme == "https" else { fatalError(…) }` in Release; http only gated by `#if DEBUG`. |
| S5 | `Config/Release.xcconfig:2-5` | H | Still has inline `TODO: replace these with real production URLs` — live ship hazard. | Fail the build if `COLLABUTE_API_URL` doesn't start with `https://` in Release (Run Script phase or xcconfig guard). |
| S6 | `project.yml:91` (entitlements block) | H | `aps-environment: development` hardcoded for all configurations. | Move to xcconfig: `APS_ENVIRONMENT = development` (Debug) / `production` (Release), reference in entitlements. |
| S7 | `Packages/Networking/Sources/Networking/APIClient.swift:109`, `:129` | H | Debug logs include full URL (queries) and a 200-byte body preview — both will contain bearer tokens on `/auth/session` and `/auth/token/refresh`. | Strip query from logged URL; remove `bodyPreview`; mark interpolations `privacy: .private`. |
| S8 | `Packages/Networking/Sources/Networking/APIClient.swift:94` | H | `appendingPathComponent` percent-escapes `?` — callers that pass `"meetings?page=1&limit=100"` get `meetings%3Fpage=1&limit=100`. Querystring filters are silently wrong. Affects `MeetingsAPI.swift:11-16` and `TasksAPI.swift:15`. | Build requests via `URLComponents`; accept a `[URLQueryItem]` argument in the request helper. |
| S9 | `Packages/Realtime/Sources/Realtime/PushService.swift:72-81` | H | `unregister()` silently skips if `deviceToken` is nil in memory — routine after a signed-out relaunch. | Persist the token to Keychain on register; read it back on `unregister()`. Also DELETE-all via a `/api/users/me/push-tokens` endpoint as a safety net. |
| S10 | `Packages/Realtime/Sources/Realtime/PushService.swift:150-161`, `:87-108` | H | APNs `userInfo` payload can carry a `url` that becomes a `TapTarget.url(URL)`. No scheme allow-list, so a malicious push can navigate to `javascript:` / custom schemes. | Reject any URL whose scheme is not `https` or the app's own scheme before constructing `.url(...)`. |
| S11 | `Packages/Auth/Sources/Auth/AuthService.swift:271` | H | `prefersEphemeralWebBrowserSession = false` — uses the shared Safari cookie jar, persists SSO across explicit signOut, leaks identity hints. | Set `prefersEphemeralWebBrowserSession = true` unless product explicitly needs cookie sharing. |
| S12 | `Packages/Chat/Sources/Chat/ChatClient.swift:28-35` | H | Rolls its own inline path-id validation and on failure returns `"/api/tasks/invalid/ai/stream"` instead of throwing — silently hits backend with a sentinel. | Call `try validatePathId(id)` from Networking; propagate the throw. |
| S13 | `Packages/Meetings/Sources/Meetings/MeetingsAPI.swift:11-16`, `Packages/Tasks/Sources/Tasks/TasksAPI.swift:15` | H | Status enum `rawValue` interpolated into querystring with no percent-encoding, and the query is glued onto the path (see S8). | Use `URLComponents` + `[URLQueryItem]`. |
| S14 | `App/CollabuteApp.swift:119` | H | `try? auth.handleCallback(url:)` — any `AuthError` from a malformed or crafted deep link is silently swallowed. | `do { try auth.handleCallback(url:) } catch { auth.lastError = … }` and surface a toast. |

### 2b. Correctness / best practices

| # | file:line | Sev | Issue | Recommended fix |
|---|---|---|---|---|
| B1 | `Packages/Networking/Sources/Networking/APIClient.swift:100-103` | H | `tokenProvider()` is awaited **twice** per request — once for logging, once for the header. Token can rotate between the two calls; doubles actor hops. | `let token = await tokenProvider(); let hasToken = token != nil; …`. |
| B2 | `Packages/Auth/Sources/Auth/AuthService.swift:151-165` and `:212-256` | H | `fetchSessionUser` and `refresh` bypass `APIClient`. They use raw `URLSession.shared`, skip the envelope unwrap, do their own HTTP-status mapping, and log differently from the rest of the app. | Move `/api/auth/session` and `/api/auth/token/refresh` onto `APIClient` (either with an explicit one-shot token override or by letting the refresh endpoint use `tokenProvider`). |
| B3 | `Packages/Audio/Sources/Audio/BufferProcessor.swift:83-120` | H | `NSLock` held on the real-time audio thread; `Array.append(contentsOf:)` and `Array.prefix`/`removeFirst(N)` allocate on the audio thread. Classic priority-inversion / glitch vector. | Replace with a pre-sized ring buffer + `os_unfair_lock`, or `OSAllocatedUnfairLock`. No allocations inside `process(buffer:)`. |
| B4 | `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:70` | H | `reconnectAttempts(-1)` — infinite reconnects, no jitter. A bad token or server outage turns into a reconnect storm. | Cap at 20 attempts with exponential backoff + jitter; surface `.failed` so the UI can prompt re-auth. |
| B5 | `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:57-87` | H | The bearer token is captured once at `connect()`; the socket has no hook to re-fetch on rotation. Long-lived sessions will reconnect with a stale token. | Re-call `tokenProvider()` on every `.reconnectAttempt` and update the manager's extra headers. |
| B6 | `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:89-97` | H | No backgrounding lifecycle — socket stays "connected" when app is suspended and thrashes on resume. | Hook `UIApplication.didEnterBackgroundNotification` → `disconnect()`, `willEnterForeground` → `connect()`. |
| B7 | `Packages/Audio/Sources/Audio/AudioCaptureService.swift:120-123` | H | `.mixWithOthers` on `.playAndRecord` — disables ducking, lets other apps corrupt capture. | Drop `.mixWithOthers` unless product explicitly requires it; confirm the `audio` `UIBackgroundModes` entitlement is intentional. |
| B8 | `Packages/Audio/Sources/Audio/AudioCaptureService.swift:150-153`, `Packages/Audio/Sources/Audio/BufferProcessor.swift:154` | H | Audio tap closure invokes `processor.process(buffer)` on the audio thread, which then takes the `NSLock` described in B3. Converter errors in `BufferProcessor.swift:154` are silently dropped (`if error != nil { return nil }`). | RT-safe processor (see B3); propagate converter errors via a shared error channel. |
| B9 | `Packages/Meetings/Sources/Meetings/RecordingSession.swift:178-186`, `:164-187` | H | `try? await api.endMeeting(...)` on session end — if the request fails, the backend never learns the meeting ended. | Use `APIError.userMessage` + surface a toast; retry on next launch via a pending-end queue. |
| B10 | `Packages/Chat/Sources/Chat/ChatSession.swift:133` | H | `messages[idx].text += text` on every stream chunk — O(n) array mutation + full view redraw per token. | Coalesce chunks with a 30–50 ms debounce or write to a reference-type buffer and publish snapshots. |
| B11 | `Packages/Profile/Sources/Profile/SettingsPrefs.swift:23-34`, `:137-145` | H | `AIModel` raw values are user-facing display labels (`"Claude Sonnet 4.5"`) used as `UserDefaults` keys; `Key` enum uses inferred case-name raw values. Any rename silently erases user preferences. | Split `storageKey: String` (stable) from `displayLabel: String`; assign explicit `= "theme"` etc. raw values to every `Key` case. |
| B12 | `Packages/DesignSystem/Sources/DesignSystem/GlassPillButton.swift:16-33` | H | Icon-only button with no `accessibilityLabel` parameter — every call site in the app omits a label, so VoiceOver reads SF Symbol codes. | Make `label: String` required in the initializer, apply `.accessibilityLabel(label)` internally. |
| B13 | `Packages/DesignSystem/Sources/DesignSystem/GlassSurface.swift:24,33` | H | Glass effect + `CBColors.card.opacity(0.55)` translucent base fails WCAG contrast in bright content. Ignores `accessibilityReduceTransparency`. | Add `@Environment(\.accessibilityReduceTransparency)` and substitute a solid `CBColors.card` fill when enabled. |
| B14 | `App/CollabuteApp.swift:129-140` | H | `DispatchQueue.main.async` inside a `.task { }` closure that is already main-actor-isolated — mixes GCD with structured concurrency. | Call directly or `await MainActor.run { … }`. |

### 2c. Cleanliness / structure (the high-leverage ones)

| # | file:line | Sev | Issue | Recommended fix |
|---|---|---|---|---|
| C1 | `Packages/Profile/Sources/Profile/SettingsScreens.swift` (672 lines) | H | Holds seven screens + shared helpers in one file. | Split at every `// MARK: -`: `SettingsHomeView.swift`, `AppearanceScreen.swift`, `RecordingSettingsScreen.swift`, `NotificationsSettingsScreen.swift`, `AISettingsScreen.swift`, `IntegrationsSettingsScreen.swift`, `PermissionsScreen.swift`, `SettingsSharedHelpers.swift`. |
| C2 | `Packages/Meetings/.../MeetingsStore.swift` + `Packages/Tasks/.../TasksStore.swift` | H | ~80% identical shape: `LoadState`, `state`, `api`, `pendingDeepLink*`, `load`/`refresh`, `id` lookup. | Extract a generic `ListStore<Item, API>` (or `protocol LoadableStore`) in `Networking` or a new `AppCore` package; concrete stores add only filtering/grouping. |
| C3 | `Packages/Meetings/.../MeetingsAPI.swift`, `Packages/Tasks/.../TasksAPI.swift`, `Packages/Profile/.../TeamAPI.swift` | H | Each redefines `EmptyPayload` / `Empty` stubs and repeats the same CRUD pattern. | Add a single `Networking.EmptyPayload` / `EmptyResponse`; consider a `protocol EntityAPI { static var basePath: String; … }` with default CRUD. |
| C4 | Every `ScrollView { VStack { ForEach … } }` in `MeetingsScreen`, `TasksScreen`, `MeetingDetailScreen:220`, `ChatHomeScreen:29`, `ScopedChatSheet:100` | H | Eager VStack renders off-screen rows for unbounded lists (transcripts, tasks, chat messages). | Replace with `LazyVStack`. |

---

## 3. Medium findings (grouped)

### 3a. Security — medium

- `Packages/Auth/Sources/Auth/AuthService.swift:126` — `try? JSONDecoder().decode(AuthUser.self, from: data)` silently drops a malformed `user=` payload. Throw `.invalidCallback` when present-but-undecodable.
- `Packages/Auth/Sources/Auth/AuthService.swift:129` — tokens persist to Keychain *before* user decode succeeds; roll back on failure.
- `Packages/Auth/Sources/Auth/AuthService.swift:119` — when JWT `exp` is missing, falls back to **7-day** trust window. Reject or default to ≤15 min.
- `Packages/Auth/Sources/Auth/AuthModels.swift:49-60` — `parseJwtExpiry` doesn't verify `parts.count == 3`; safe today but add explicit guard. Note in doc that this is a scheduling hint, not a trust check (server is authoritative).
- `Packages/Auth/Sources/Auth/KeychainTokenStore.swift:59` — missing `kSecUseDataProtectionKeychain = true` (matters for macCatalyst/macOS targets); also no re-assertion of `kSecAttrAccessible` on the update path (line 63-66).
- `Packages/Auth/Sources/Auth/KeychainTokenStore.swift:48-54` — consider `kSecAccessControl` with `.userPresence` for the refresh token; decide `kSecAttrAccessGroup` explicitly.
- `Packages/Networking/Sources/Networking/APIClient.swift:10-16` — `validatePathId` is a blacklist, misses `;`, `..`, whitespace, unicode RTL overrides, `@`. Prefer a `[A-Za-z0-9_-]{1,64}` or UUID allow-list.
- `Packages/Realtime/Sources/Realtime/NotificationCenter.swift:167-172` — `clearAll()` on signOut doesn't also tear down the realtime socket or clear APNs badges; races with still-delivered events.
- `Packages/Meetings/Sources/Meetings/RecordingSession.swift:88-91` — `String(describing: error)` leaks internal details into user-visible `.failed` state.
- `App/CollabuteApp.swift:88` / `App/AppDelegate.swift:13` — `nonisolated(unsafe) static weak var pushService` — leaks across SwiftUI previews/test reinitialization. Use an actor-isolated registry or injection.

### 3b. Best practices — medium

- `Packages/Audio/Sources/Audio/AudioStreamClient.swift:43-47` — token stored as plain `String` on an `@Observable`; mirror `RealtimeEventsClient`'s `tokenProvider` pattern.
- `Packages/Audio/Sources/Audio/AudioStreamClient.swift:89-96` — `chunkQueue` bounded at 100 but `!= .notConnected` accepts `.connecting`/`.disconnected`; unbounded growth during failed connects.
- `Packages/Audio/Sources/Audio/AudioStreamClient.swift:125-128` — `.error` handler sets `.failed` but does not tear down the socket; manager keeps reconnecting.
- `Packages/Audio/Sources/Audio/AudioCaptureService.swift:166-192` — rapid audio-route changes can stack concurrent `rebuildTapAndStart` tasks.
- `Packages/Meetings/Sources/Meetings/RecordingSession.swift:207-218` — `startTicking` 200 ms timer never pauses on `scenePhase != .active`. Battery drain.
- `Packages/Meetings/Sources/Meetings/RecordingSession.swift:92-105` — `"dev-…"` meetingId gated only on `#if DEBUG`. Add `#if DEBUG && !PRODUCTION` or a runtime `CBEnvironment.isDev` flag.
- `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:48-55` — `events()` overwrites `continuation` on each call; earlier subscribers silently stop receiving.
- `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:108-111` — `reconnectAttempt` cast to `Int` silently fails because SocketIO emits `NSNumber`; attempt always 0.
- `Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift:129-215` — `guard let … else { return }` throughout wire-event decode. Log decode failures in DEBUG.
- `Packages/Realtime/Sources/Realtime/RealtimeEvents.swift:54-66` — `WireEvents` declares `meetingStarted/meetingEnded/notificationSent/error` but nothing subscribes; either wire or delete.
- `Packages/Realtime/Sources/Realtime/PushService.swift:87-108` — `Task { @MainActor in … }` via `MainActor.run` from async delegates is redundant; mark delegate methods `@MainActor` or just `await MainActor.run { … }` directly.
- `Packages/Realtime/Sources/Realtime/PushService.swift:40-53` — denied-once and not-yet-asked indistinguishable; also consider `.provisional` push.
- `Packages/Realtime/Sources/Realtime/NotificationCenter.swift:131-139` — per-toast auto-dismiss Tasks are not held/cancelled on `clearAll()`.
- `Packages/Meetings/Sources/Meetings/MeetingsStore.swift:34` — `api.list()` returns all meetings then filters to this-week; pass `since=` query param.
- `Packages/Tasks/Sources/Tasks/TasksAPI.swift:11-18` — no pagination.
- `Packages/Chat/Sources/Chat/ChatClient.swift:114-123` — O(n²) byte-by-byte `Data` append when draining non-2xx body; collect into `[UInt8]` first.
- `Packages/Chat/Sources/Chat/ChatSession.swift:112-127` — no auto-retry on transient transport errors; user-initiated only.
- `Packages/Chat/Sources/Chat/MDText.swift:62-78` — `AttributedString(markdown:)` preserves `javascript:` / custom-scheme links in assistant output. Scrub link runs to `http`/`https`/`mailto` before returning.
- `Packages/Chat/Sources/Chat/MDText.swift:50-60` — hand-rolled subset (`- `, `**bold**`) breaks on fenced code, tables, numbered lists; document or adopt `MarkdownUI`.
- `Packages/Meetings/Sources/Meetings/MeetingDetailScreen.swift:403-406` and `Packages/Tasks/Sources/Tasks/TaskDetailScreen.swift:315-318` — `loadTranscript` / `loadInsight` errors silently swallowed; infinite spinner.
- `Packages/Profile/Sources/Profile/PermissionsService.swift:50-56` — use `let granted = await AVAudioApplication.requestRecordPermission()` instead of `withCheckedContinuation`.
- `Packages/Profile/Sources/Profile/PermissionsService.swift:61` — notification options missing `.timeSensitive` + `.providesAppNotificationSettings` given the Quiet Hours feature.
- `Packages/Profile/Sources/Profile/PermissionsService.swift:108` — mapping `.writeOnly` → `.granted` is a lie; the app reads events.
- `App/RootView.swift:20` — raw-`Int` tab selection; use `enum RootTab: Hashable`.
- `Packages/DesignSystem/Sources/DesignSystem/CBTokens.swift:40-50` — `CBTypography` uses fixed `.system(size:)` with no Dynamic Type support.
- `Packages/DesignSystem/Sources/DesignSystem/SwitchKnob.swift` preview — `@Previewable` + explicit `return ZStack`; drop the explicit return.

### 3c. Cleanliness — medium

- `Packages/Meetings/Sources/Meetings/MeetingDetailScreen.swift` (448) — split into `MeetingDetailScreen.swift`, `MeetingDetailHeader.swift`, `MeetingDetailSummary.swift`, `MeetingDetailActions.swift`.
- `Packages/Tasks/Sources/Tasks/TasksScreen.swift` (358) / `TaskDetailScreen.swift` (358) — extract `TaskRowView.swift`, `TasksSearchSheet.swift`, `TaskDetailFactRows.swift`, `TaskDetailInsight.swift`.
- `Packages/Profile/Sources/Profile/ProfileScreen.swift` (343) — split `ProfileRoute`, `ComingSoonScreen`, `TeamMembersScreen` into own files.
- `Packages/Chat/Sources/Chat/ScopedChatSheet.swift:20` and `Packages/Chat/Sources/Chat/ChatHomeScreen.swift:8` — `ChatSession` is re-instantiated inside the `.sheet { }` builder on each present; history is lost on dismiss. Hoist session ownership to the parent's `@State`.
- `Packages/Profile/Sources/Profile/SettingsScreens.swift:519-523` (`0x5E6AD2`, `0xE01E5A`, `0x4285F4`, `0x2684FF`), `:157`, `:232-234`; `Packages/Profile/Sources/Profile/SettingsPrimitives.swift:47, 64` (`0xfca5a5`); `Packages/DesignSystem/Sources/DesignSystem/Avatar.swift:3-10` — hex colors outside `CBTokens`. Add `CBColors.dangerFg`, `CBColors.brandLinear/Slack/Google/Jira`, `CBColors.avatarPalette`.
- `Packages/Profile/Sources/Profile/SettingsScreens.swift:10` — `SettingsHomeView.teamAPI` stored but never read.
- `Packages/Profile/Sources/Profile/SettingsScreens.swift:424-431` — `IntegrationEntry` struct never referenced.
- `Packages/Meetings/Sources/Meetings/MeetingsScreen.swift:259-278` — `errorState(_:)` defined but never called.
- `Packages/Tasks/Sources/Tasks/TasksStore.swift:28` — `pendingDeepLinkTaskId` written to but never consumed.
- `Packages/Tasks/Sources/Tasks/TasksScreen.swift:82-88` — `Create task` dialog buttons are no-op stubs.
- `Packages/Meetings/Sources/Meetings/MeetingDetailScreen.swift:380-384` / `Packages/Tasks/Sources/Tasks/TaskDetailScreen.swift:100-104` — duplicate toast implementation. Extract a `ToastOverlay` modifier in DesignSystem.
- `App/CollabuteApp.swift:36-71` — four near-identical `[weak auth] … await MainActor.run { auth?.currentAccessToken() }` closures. Extract one `let tokenProvider = …`.
- `App/CollabuteApp.swift:67-73` — `[weak auth]` captured twice (outer + inner); drop the outer.
- `Packages/Auth/Sources/Auth/AuthService.swift:280-285` + `AuthModels.swift` — `base64UrlDecode` duplicated.
- `Packages/Networking/Sources/Networking/APIClient.swift:170-179` — `nonisolated(unsafe)` static ISO8601 formatters; fine, but wrap behind a helper to avoid accidental mutation.
- `Config/Debug.xcconfig:2-3`, `Config/Release.xcconfig:3-4` — `http:/$()/...` xcconfig escape is fragile; move URLs into Info.plist directly or use a plist preprocessor.

---

## 4. Low / nit findings

Covered in agent reports but not individually enumerated here. Grouped themes, all with file:line references already pinned in the original per-agent tables:

- **Accessibility labels missing on icon-only buttons** across `MeetingsScreen`, `MeetingDetailScreen`, `TasksScreen`, `TaskDetailScreen`, `Composer`, `ScopedChatSheet`, `ProfileScreen`.
- **`.accessibilityAddTraits(.isSelected)`** missing on tab/filter chips (`TasksScreen`, `MeetingDetailScreen`).
- **`DateFormatter` allocated per-row** in several list/detail screens; hoist to `static let`.
- **`O(n)` lookups** in `MeetingsStore.meetingById` — cache an `[String: MeetingListItem]` index.
- **Magic path strings** (`/api/meetings`, `/api/external-tasks`, `/api/tasks/…/ai/stream`) — extract to `enum *Path`.
- **Stray `Button("Name") {}` / `Button("Photo") {}`** in `ProfileScreen:82-84`.
- **`_VariadicView` SPI** usage in `SettingsPrimitives.swift:124-145` — flag for future SwiftUI breakage.
- **`AvatarStack.max`** shadows `Swift.max`; rename to `limit`.
- **RootView `onDismiss: { /* comment */ }`** no-op — delete or make explicit.

---

## 5. Project-level gaps

- **Zero test targets.** `project.yml` has `testTargets: []`. At minimum, add unit tests for `KeychainTokenStore`, `AuthTokens.parseJwtExpiry`, `validatePathId`, `APIClient` error mapping, and the OAuth callback parser (`AuthService.handleCallback`). These are cheap, high-value, and pin the security surface.
- **No accessibility audit.** Dynamic Type, VoiceOver labels, WCAG contrast on glass surfaces, and selection traits all need a systematic pass. Recommend wiring `xcodebuild test -enableAddressSanitizer NO` + an accessibility audit using `XCUIAccessibilityAudit` in a simulator test target.
- **No localization.** Every user-facing string is a Swift literal, including error messages and system-critical text ("Session expired", "Try again"). Plan `LocalizedStringKey` adoption before adding a second language.
- **No cert pinning / no ATS policy document.** Decide explicitly: pin the gateway certificate in Release, or accept system trust and document the decision. Current `Info.plist` has no `NSAppTransportSecurity` block at all.
- **Release xcconfig still a stub.** `Config/Release.xcconfig` ships with an inline `TODO` comment.
- **`DevelopmentTeam T5BZXCGCW8` committed to `project.yml:22`** — low-risk but prefer per-developer override.
- **`DerivedData/` committed** (present in the repo listing at the start). Should not be.
- **Vendored Socket.IO `.build/index-build/`** directories are inside `Packages/{Audio,Meetings,Realtime}` — these are SPM caches and should be `.gitignored` (they already are via `Packages/*/.build/` — confirm they're not tracked).

---

## 6. Suggested fix order

Land in this order. Each block is independent; each bullet is a commit-sized change.

**Block 1 — unbreak & secure the OAuth surface**

1. Fix `MeetingsScreen.swift:67-89` so the app compiles clean from an empty DerivedData (S1).
2. `project.yml`: move `aps-environment` to xcconfig with `development` (Debug) / `production` (Release). Verify on a fresh push sandbox token (S6).
3. `Config/Release.xcconfig`: replace placeholder URLs, add a build-phase guard that fails Release if `COLLABUTE_API_URL` isn't `https://` (S5).
4. `Packages/Networking/Sources/Networking/Config.swift`: stop force-unwrapping; require `https` in Release; Debug may fall back to `http://localhost` (S4).
5. `Packages/Networking/Sources/Networking/APIClient.swift`: strip query from logs, remove the body preview, mark sensitive interpolations `privacy: .private` (S7). While here: single `tokenProvider()` call (B1), and `URLComponents`-based request builder (S8).
6. `App/CollabuteApp.swift:119`: surface `handleCallback` errors (S14).

**Block 2 — OAuth redesign**

Needs a backend change too, so plan jointly:

1. Backend: return a one-time `code` on mobile OAuth callback; exchange over TLS body for token + refresh (S2).
2. Mobile: add PKCE verifier + `state` nonce; verify on callback.
3. `prefersEphemeralWebBrowserSession = true` unless product says otherwise (S11).

**Block 3 — Realtime & audio transport**

1. `RealtimeEventsClient.swift` + `AudioStreamClient.swift`: switch to `extraHeaders` with a re-fetched token (S3, B5).
2. Enforce `wss` in Release (adjacent to S4/S5 fixes).
3. Background lifecycle hooks (B6); cap reconnect attempts with jitter (B4).
4. `AudioStreamClient.swift:89-96`: gate enqueue on `.connected` (medium).
5. APNs: persist device token to Keychain; scheme allow-list on push-payload URLs (S9, S10).

**Block 4 — centralize + deduplicate**

1. Route `AuthService.refresh` and `fetchSessionUser` through `APIClient` (B2). Delete the inline `URLSession.shared` calls.
2. Extract `Networking.EmptyPayload` / `EmptyResponse`; dedupe per-API stubs (C3).
3. Generic `ListStore<Item, API>` consolidating `MeetingsStore` + `TasksStore` (C2).
4. Replace `DispatchQueue.main.async` inside `.task { }` with direct main-actor calls (B14).
5. Extract one `tokenProvider` closure in `CollabuteApp.init` (medium/cleanliness).

**Block 5 — audio correctness**

1. Ring buffer + `OSAllocatedUnfairLock` in `BufferProcessor` (B3).
2. Drop `.mixWithOthers`; propagate converter errors (B7, B8).
3. Pause `startTicking` on background (medium).

**Block 6 — file splits & UI hygiene**

1. Split `SettingsScreens.swift` (C1), `MeetingDetailScreen`, `TasksScreen`, `TaskDetailScreen`, `ProfileScreen` (medium).
2. Swap all `VStack`/`ForEach` → `LazyVStack` inside `ScrollView` (C4).
3. `GlassPillButton` requires `label:` param (B12); `GlassSurface` respects `accessibilityReduceTransparency` (B13).
4. Move hex colors into `CBTokens` (danger, brands, avatars).
5. `ChatSession` ownership lifted out of `.sheet { }` (medium).
6. `MDText` scheme allow-list on link runs (medium).
7. Stabilize `SettingsPrefs` storage keys (B11).

**Block 7 — tests + accessibility**

1. Unit-test Keychain, JWT parse, `validatePathId`, `APIClient` error mapping, `handleCallback`.
2. Accessibility audit pass: Dynamic Type on typography, labels on icon buttons, selected traits on chips.
3. Stub localization scaffolding (adopt `LocalizedStringKey` at least in Settings/Auth).

---

## 7. Method notes

This review was produced by four parallel Explore passes (security core / realtime+audio / features / profile+design-system), each producing file:line findings independently. The report consolidates and deduplicates. Findings S1 (compile break), S2 (token in querystring), S4 (cleartext default), and B1 (double `tokenProvider()` call) were spot-checked against the source before this document was written. No code was modified.

Per-agent raw reports are available on request — each referenced exact line numbers for every finding, and those references have been preserved verbatim in this document.
