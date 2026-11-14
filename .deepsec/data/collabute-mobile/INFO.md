# collabute-mobile

## What this codebase does

Native SwiftUI iOS app for Collabute. It authenticates users, lists meetings and tasks, records meeting audio, streams audio/transcript data over Socket.IO, streams AI chat responses over SSE, registers APNs push tokens, and opens notification/deep-link targets into meetings or tasks. XcodeGen owns the app project; local Swift packages own Auth, Networking, Audio, Meetings, Tasks, Chat, Profile, Realtime, and DesignSystem.

## Auth shape

- `AuthService.login` starts mobile OAuth with PKCE through `ASWebAuthenticationSession`.
- `AuthService.handleCallback` accepts only `collabute-mobile://auth/callback`, verifies the pending PKCE state, exchanges `exchange_code` plus `code_verifier`, and clears pending PKCE before network exchange.
- `KeychainTokenStore` stores `AuthTokens` and `AuthUser` using generic-password Keychain items with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
- `AuthService.currentAccessToken` feeds bearer tokens into `APIClient`, `ChatClient`, `RealtimeEventsClient`, and `RecordingSession`.
- `APIClient` centralizes JSON REST calls, bearer injection, status mapping, and path-only logging.

## Threat model

Highest-impact attacker goals are account/session takeover, stealing bearer or refresh tokens, sending forged OAuth callbacks, and forcing authenticated traffic to attacker-controlled or cleartext endpoints. Next priorities are cross-account access through unvalidated meeting/task IDs, unsafe notification/deep-link navigation, leaking private transcript/chat/audio content in logs, and leaving device push tokens registered after sign-out.

## Project-specific patterns to flag

- Any new URL callback handling should preserve the `AuthService.handleCallback` scheme/host/path/state checks; DEBUG-only dev deep links must stay compile-gated.
- Any path interpolation for meeting, task, push-token, or chat endpoints should use `validatePathId` or equivalent before constructing `/api/.../\(id)` paths.
- Any REST/SSE/socket client should avoid logging bearer tokens, request/response bodies, transcript text, chat content, or full URLs containing query values.
- Any Socket.IO authentication should use `connect(withPayload:)` with `forceWebsockets(true)` so tokens do not fall back into polling query strings.
- Any Release backend URL change should keep the `CBEnvironment` and Xcode pre-build HTTPS/WSS guard semantics.

## Known false-positives

- `Config/Debug.xcconfig` intentionally uses localhost HTTP for local development; Release has runtime and pre-build HTTPS/WSS guards.
- `RecordingSession` can skip WebSocket connection when no token is available for dev/offline preview; authenticated backend calls still go through `APIClient`.
- `App/CollabuteApp.swift` has a DEBUG-only `collabute-mobile://dev/meeting/...` handler for simulator testing.
- APNs device tokens are persisted in `UserDefaults` so sign-out after relaunch can unregister the device; they are not session bearer tokens.
- `ChatClient` logs SSE line timing and short previews for streaming diagnostics; review whether payload previews include sensitive content before treating it as intentional.
