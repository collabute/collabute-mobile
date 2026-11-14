# [MEDIUM] Settings cache is global, persistent, and not tied to the authenticated account

**File:** [`Packages/Profile/Sources/Profile/SettingsDataCache.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Profile/Sources/Profile/SettingsDataCache.swift#L3-L49) (lines 3, 4, 5, 6, 22, 26, 27, 47, 49)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Finding

SettingsDataCache stores profile.teamMembers, profile.integrationsStatus, and profile.billing under a fixed namespace in UserDefaults and load() returns entries without checking freshness or ownership. The cache has no clear/remove API, and sign-out only clears keychain auth state in the traced AuthService flow. As a result, sensitive workspace metadata such as member emails, integration account emails/workspace names, and billing usage can survive sign-out and be displayed to a later signed-in user on the same device.

## Recommendation

Include authenticated user/org identity in cache keys or entries, reject mismatched entries on load, use freshness checks for sensitive snapshots, and add a clearAll method invoked during logout/session expiry/account changes.
