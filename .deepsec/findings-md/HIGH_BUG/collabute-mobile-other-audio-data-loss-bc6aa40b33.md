# [HIGH_BUG] Disconnect only flushes one batch of queued audio

**File:** [`Packages/Audio/Sources/Audio/AudioStreamClient.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Audio/Sources/Audio/AudioStreamClient.swift#L107-L246) (lines 107, 109, 118, 239, 241, 246)
**Project:** collabute-mobile
**Severity:** HIGH_BUG  •  **Confidence:** high  •  **Slug:** `other-audio-data-loss`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

finishAndDisconnect says it flushes whatever is left, but it calls flushPending only once. flushPending sends at most batchSize chunks because it takes chunkQueue.prefix(batchSize), then finishAndDisconnect emits audio:end, disconnects, and clears chunkQueue. Any backlog beyond the first five chunks is silently discarded, which can lose recorded meeting audio and produce incomplete transcripts after reconnects or delayed socket sends.

## Recommendation

Add a finish-specific drain path that sends all queued chunks before audio:end/disconnect, ideally with server acknowledgements or a bounded drain timeout before clearing the queue.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-23)
