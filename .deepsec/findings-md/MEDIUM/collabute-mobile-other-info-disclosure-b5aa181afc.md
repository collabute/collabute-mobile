# [MEDIUM] Push token unregister runs after sign-out clears bearer tokens

**File:** [`App/CollabuteApp.swift`](https://github.com/collabute/collabute-mobile/blob/develop/App/CollabuteApp.swift#L48-L224) (lines 48, 224)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

The app unregisters APNs tokens only after observing `.signedOut` or `.sessionExpired`, but the explicit sign-out path in `AuthService.signOut()` clears the Keychain before setting the state. Because the shared `APIClient` gets its bearer from `auth.currentAccessToken()`, `pushService.unregister()` can send `/api/users/me/push-tokens/{token}` without Authorization and silently ignores failure. A device that has signed out can therefore remain registered for the previous account and continue receiving private meeting/task notifications.

## Recommendation

Unregister the push token while a valid access token is still available, then clear auth tokens. Make sign-out an async app-level flow or pass an access-token snapshot into `PushService.unregister`, and do not silently discard unregister authorization failures.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
