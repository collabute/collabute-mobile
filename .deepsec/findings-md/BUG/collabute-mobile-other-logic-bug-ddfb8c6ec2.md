# [BUG] Realtime event stream is permanently finished on disconnect

**File:** [`Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Realtime/Sources/Realtime/RealtimeEventsClient.swift#L48-L97) (lines 48, 50, 51, 96, 97)
**Project:** collabute-mobile
**Severity:** BUG  •  **Confidence:** high  •  **Slug:** `other-logic-bug`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

events() exposes a single AsyncStream continuation, and disconnect() finishes and clears that continuation. App/CollabuteApp subscribes to realtime.events() once in its root .task; after sign-out calls disconnect(), that for-await loop completes. A later sign-in reconnects the socket but has no active stream consumer, so realtime notifications and store refresh events are dropped until app restart.

## Recommendation

Keep the event stream alive across intentional socket disconnects, or recreate and consume a new stream on each authenticated connect cycle.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-22)
