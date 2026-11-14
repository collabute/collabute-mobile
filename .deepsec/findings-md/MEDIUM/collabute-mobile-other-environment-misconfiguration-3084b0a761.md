# [MEDIUM] Release builds are configured to send production-signed traffic to dev backends

**File:** [`Config/Release.xcconfig`](https://github.com/collabute/collabute-mobile/blob/develop/Config/Release.xcconfig#L5-L9) (lines 5, 6, 9)
**Project:** collabute-mobile
**Severity:** MEDIUM  •  **Confidence:** high  •  **Slug:** `other-environment-misconfiguration`

## Owners

**Suggested assignee:** `muperdev@gmail.com` _(via last-committer)_

## Finding

The Release configuration sets COLLABUTE_API_URL and COLLABUTE_WS_URL to dev Railway hosts while also setting APS_ENVIRONMENT to production. Release/TestFlight/App Store builds carry real bearer tokens, meeting audio, transcripts, task data, chat prompts, and APNs registration traffic; routing that data to a dev backend weakens the production trust boundary and can expose real user data to staging/dev infrastructure. README.md describes Release as production URLs, and project.yml injects these xcconfig values into Info.plist. The HTTPS/WSS guards mitigate cleartext transport, but they do not prevent a production build from using the wrong environment.

## Recommendation

Split TestFlight/staging and App Store/production configurations. Point App Store Release at production hosts, keep staging/dev hosts in a separate configuration, and add a Release build guard or host allow-list that fails if production builds use dev/staging domains.

## Recent committers (`git log`)

- Mup <muperdev@gmail.com> (2026-04-22)
