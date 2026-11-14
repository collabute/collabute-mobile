# [HIGH_BUG] Recording save reports success before meeting finalization succeeds

**File:** [`Packages/Meetings/Sources/Meetings/RecordingSession.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Meetings/Sources/Meetings/RecordingSession.swift#L281-L310) (lines 281, 284, 295, 307, 310)
**Project:** collabute-mobile
**Severity:** HIGH_BUG  •  **Confidence:** high  •  **Slug:** `other-data-loss`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

`stop(save:)` flips state to `.finished` immediately, causing the recording UI to dismiss and navigate as though the meeting was saved. The actual cleanup and `api.endMeeting` call run later in a detached background task, and any endMeeting failure is only logged as non-fatal. A transient network error, token expiry, or backend failure can therefore leave a recording unfinalized or without summary/task generation while the user sees a successful save path and gets no retry or recovery prompt.

## Recommendation

Do not mark the recording as successfully finished until the finalize path has either succeeded or been durably queued for retry. Persist pending finalizations, retry with backoff when offline/token refresh resolves, and surface a recoverable error state if finalization cannot be confirmed.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
