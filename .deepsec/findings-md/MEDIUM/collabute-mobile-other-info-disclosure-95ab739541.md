# [MEDIUM] Meeting search terms are embedded in publicly logged request paths

**File:** [`Packages/Meetings/Sources/Meetings/MeetingsAPI.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Meetings/Sources/Meetings/MeetingsAPI.swift#L41-L42) (lines 41, 42)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

The meeting search query is interpolated into the path string passed to APIClient (`/api/meetings/search?q=...`). Tracing the call shows APIClient logs the full normalized path with public OSLog privacy for request, offline, and response logging, so private search terms can be written to device logs. In this app, search terms may include sensitive meeting names, transcript phrases, participant names, or other private meeting content. The path ID validation elsewhere is sound, but query values should not be included in public logs.

## Recommendation

Build query URLs with URLComponents/URLQueryItem and change APIClient logging to strip or privatize query strings before logging, e.g. log only `/api/meetings/search` and keep query values out of public OSLog fields.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-23)
