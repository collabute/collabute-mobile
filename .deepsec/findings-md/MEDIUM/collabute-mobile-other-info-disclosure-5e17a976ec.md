# [MEDIUM] API logs expose query-bearing request paths

**File:** [`Packages/Networking/Sources/Networking/APIClient.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Networking/Sources/Networking/APIClient.swift#L108-L147) (lines 108, 126, 128, 136, 139, 147)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

APIClient builds normalizedPath from the caller-supplied path, preserving query strings, then logs that value as public OSLog data for request, offline, transport-error, and response events. Callers pass user-influenced query values, for example meeting search uses /api/meetings/search?q=<query>&limit=... . This can expose private search terms, resource identifiers, and any future token-like query parameters in device logs despite the comment explicitly saying queries may carry tokens and should not be logged.

## Recommendation

Log only method plus a redacted route/path without query or fragment. Build a separate logging URL with URLComponents and clear query/fragment, or mark dynamic path data private and explicitly redact query values. Prefer typed query construction at call sites so sensitive values are never concatenated into the logged path string.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-22)
