# [BUG] Failed capture starts leave notification observers installed

**File:** [`Packages/Audio/Sources/Audio/AudioCaptureService.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Audio/Sources/Audio/AudioCaptureService.swift#L120-L145) (lines 120, 122, 125, 144, 145)
**Project:** collabute-mobile
**Severity:** BUG  •  **Confidence:** high  •  **Slug:** `other-resource-leak`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

start installs audio interruption, route, and engine-configuration observers before rebuildTapAndStart succeeds. If rebuildTapAndStart throws, the catch path rethrows without removing those observers, and state has not yet been set to running. A later stop call returns immediately for idle state, so repeated failed starts can stack stale observers and trigger duplicate route-change rebuild work.

## Recommendation

Install observers only after the engine starts successfully, or use a defer/catch cleanup path that removes observers on startup failure. Also make stop cleanup observers even when the state is idle but observer tokens exist.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-23)
