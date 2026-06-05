# [MEDIUM] Forged custom-scheme URLs can force the app into signed-out state

**File:** [`App/CollabuteApp.swift`](https://github.com/collabute/collabute-mobile/blob/develop/App/CollabuteApp.swift#L165-L181) (lines 165, 177, 181)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-auth-state-tampering`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

`onOpenURL` forwards every non-debug URL to `auth.handleCallback`, then calls `auth.markCallbackError` on any error. Since `collabute-mobile` is a public custom URL scheme, another app or website can open `collabute-mobile://auth/callback?error=...` or any malformed callback. Outside an active login, this still drives `markCallbackError`, which sets auth state to signed out, disconnects realtime, clears notifications, and may unregister push delivery. The PKCE state check prevents account takeover, but the app-level error handling turns rejected callbacks into an unauthenticated session-disruption primitive.

## Recommendation

Only process auth callbacks when the URL matches the exact auth callback route and a login is in progress. Ignore unrelated or stale custom-scheme URLs while signed in, and avoid changing auth state on invalid callbacks unless the current state is `.signingIn`.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
