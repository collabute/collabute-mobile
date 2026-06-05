# [MEDIUM] Forged auth deep links can force a signed-out state

**File:** [`Packages/Auth/Sources/Auth/AuthService.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Auth/Sources/Auth/AuthService.swift#L143-L304) (lines 143, 156, 162, 272, 298, 304)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-forced-logout`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

AuthService.handleCallback is used for app-opened URLs and only validates scheme/host/path before returning callback errors. A crafted URL such as collabute-mobile://auth/callback?error=x reaches the error branch, clears pendingPKCE before any PKCE state check, and throws. A stale or forged auth callback with no pending login throws invalidState. markCallbackError then sends every callback error into fail(), and fail() unconditionally sets state to .signedOut without clearing Keychain tokens. Because App/CollabuteApp.swift routes opened URLs into handleCallback and treats .signedOut as a real logout side effect, an attacker-controlled website/app can invoke the custom URL scheme to force the UI signed out, disconnect realtime, and unregister push notifications while the bearer token remains loadable from Keychain.

## Recommendation

Ignore invalid/stale callbacks when no PKCE login is pending, and do not transition an existing signed-in session to .signedOut for malformed deep links. Verify the callback state before honoring an OAuth error or clearing pendingPKCE. Route non-auth collabute-mobile links outside AuthService, and reserve token clearing/logout side effects for explicit signOut or server-confirmed session expiry.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
