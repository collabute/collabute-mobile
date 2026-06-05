# [MEDIUM] Private chat stream content is logged publicly

**File:** [`Packages/Chat/Sources/Chat/ChatClient.swift`](https://github.com/collabute/collabute-mobile/blob/develop/Packages/Chat/Sources/Chat/ChatClient.swift#L186-L195) (lines 186, 191, 195)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-info-disclosure`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

processSSELine converts each SSE data payload into jsonText, takes a 60-character preview, and logs it at notice level with privacy .public. These SSE payloads include assistant chunks, retrieval summaries, and errors for authenticated meeting/task chats, which can be derived from private transcripts, task descriptions, and user questions. The comment explicitly says privacy redaction is stripped for simulator readability, and the log is not DEBUG-gated.

## Recommendation

Do not log raw SSE payload previews. Log only metadata such as event type, line number, elapsed time, and payload length, or mark payload content private and gate verbose diagnostics behind DEBUG/internal builds.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-22)
