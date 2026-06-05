# [BUG] Realtime event consumer is permanently stopped after disconnect

**File:** [`App/CollabuteApp.swift`](https://github.com/collabute/collabute-mobile/blob/develop/App/CollabuteApp.swift#L205-L225) (lines 205, 224, 225)
**Project:** collabute-mobile
**Severity:** BUG  •  **Confidence:** high  •  **Slug:** `other-realtime-lifecycle-bug`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

The root `.task` creates one `realtime.events()` stream and consumes it with a single `for await` loop. `handleAuthChange` calls `realtime.disconnect()` on signed-out or session-expired states; the traced `RealtimeEventsClient.disconnect()` finishes that stream. After the loop exits, later sign-in only calls `realtime.connect()` and never creates a new event stream consumer, so realtime events are no longer ingested for the rest of the app process.

## Recommendation

Keep the event-consumption task alive across reconnects, or recreate the `realtime.events()` stream whenever the user signs in after a disconnect.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-24)
