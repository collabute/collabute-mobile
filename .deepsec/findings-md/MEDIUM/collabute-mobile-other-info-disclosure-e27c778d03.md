# [MEDIUM] Unscoped team-member cache can leak one account's workspace members to the next signed-in user

**File:** [`Packages/Profile/Sources/Profile/ProfileScreen.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Profile/Sources/Profile/ProfileScreen.swift#L27-L421) (lines 27, 30, 69, 252, 310, 421)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

ProfileScreen loads cached team members from SettingsDataCache during init without checking the current authenticated user or organization, treats a fresh cache as authoritative, and saves fetched members back to the same global cache key. AuthService.signOut() only clears Keychain auth state, not this UserDefaults-backed settings cache. On a shared device, user A can load Profile/Team members, sign out, and user B can sign in shortly after; ProfileScreen will initialize with user A's cached team members, skip reloading if the cache is fresh, and display member names/emails/roles in TeamMembersScreen. Even stale cached members are assigned to state before a reload attempt, so network failure can leave prior-account data visible.

## Recommendation

Scope cached settings data by authenticated userId or organizationId and verify that owner before loading, or clear all profile/settings caches on sign-out and account changes. Avoid rendering cached team-member data until its owner matches the active session; force a reload after login/account switch even when a prior cache is fresh.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
