# [MEDIUM] Push token unregister can silently fail after sign-out

**File:** [`Packages/Realtime/Sources/Realtime/PushService.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Realtime/Sources/Realtime/PushService.swift#L151-L164) (lines 151, 158, 159, 164)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

PushService.unregister deletes /api/users/me/push-tokens/{token}, but App/CollabuteApp calls it only after AuthService.signOut has already cleared Keychain tokens and moved auth.state to signedOut. APIClient then sends the DELETE without a bearer token, the error is swallowed, and the persisted APNs token is removed locally. The backend can keep delivering meeting/task/mention notifications to a device the user believes has been signed out, exposing private notification content on shared or lost devices.

## Recommendation

Run push unregister before clearing auth credentials, make sign-out await that operation, and do not remove the persisted device token until the server confirms unregister or a durable retry path is queued.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
