# [MEDIUM] Integration and billing screens render account data from an unscoped persistent cache

**File:** [`Packages/Profile/Sources/Profile/SettingsScreens.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Profile/Sources/Profile/SettingsScreens.swift#L328-L1303) (lines 328, 906, 1090, 1303)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

IntegrationsSettingsScreen initializes its connection snapshot from SettingsDataCache.load(.integrationsStatus) before any authenticated refresh, then saves Google/Vercel emails, Slack workspace details, and provider status back to the same cache. BillingScreen does the same for billing status and entitlement data, including plan, usage, team-size, and renewal information. Because the underlying cache is global UserDefaults state and is not scoped to the authenticated user or organization, a second account on the same device can see the previous account's cached integration and billing data until refresh completes, and billing/integration caches use load rather than loadFresh so stale data can persist indefinitely.

## Recommendation

Scope cached settings snapshots by authenticated user or organization id and verify the owner before rendering. Clear profile/settings caches on sign-out, session expiry, and account switch; consider showing neutral placeholders until the current user's authenticated fetch completes.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
