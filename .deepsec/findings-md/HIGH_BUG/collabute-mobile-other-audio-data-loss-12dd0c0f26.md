# [HIGH_BUG] Audio callback performs blocking allocation-heavy work

**File:** [`Packages/Audio/Sources/Audio/BufferProcessor.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Audio/Sources/Audio/BufferProcessor.swift#L110-L227) (lines 110, 157, 160, 162, 164, 215, 227)
**Project:** collabute-mobile
**Severity:** HIGH_BUG  •  **Confidence:** high  •  **Slug:** `other-audio-data-loss`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

process runs from the AVAudioEngine tap thread, but it takes an NSLock, appends into a growable Array, repeatedly allocates Array(accumulator.prefix(...)), shifts the accumulator with removeFirst, and calls makeChunkPayload while still holding the lock. makeChunkPayload then creates Data and base64-encodes the chunk. Under load or route changes, this can block the audio callback long enough to drop or corrupt captured audio chunks.

## Recommendation

Keep the audio tap real-time safe: use a preallocated ring buffer or other bounded structure, avoid blocking locks on the tap thread, and move chunk serialization/base64 encoding and AsyncStream emission onto a non-realtime worker path.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-23)
