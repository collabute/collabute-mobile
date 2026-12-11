# App Store submission runbook

How to take this repository to an App Store submission, what App Store Connect needs, and what is still
open. Last updated 2026-12-10 against `develop` (post hardening PRs #31–#33, Socket.IO system trust PR #36,
and AuthKit callback hardening). Re-check the "Blockers" table before every submission.

- App: **Collabute**, bundle ID `com.collabute.mobile`, widget extension `com.collabute.mobile.widgets`,
  watchOS companion app `com.collabute.mobile.watchkitapp`, watchOS widgets `com.collabute.mobile.watchkitapp.widgets`
- Team: `T5BZXCGCW8`; App Group `group.com.collabute.mobile`
- iPhone (`TARGETED_DEVICE_FAMILY = 1`, portrait + landscape, iOS 26.0+) + Apple Watch (`TARGETED_DEVICE_FAMILY = 4`, watchOS 26.0+)
- Version 1.0.0, build 29 (`project.yml`: `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`)
- App Store builds use the **Release** configuration (`CollabuteMobile Production` scheme, `https://api.collabute.ai`).
  The `CollabuteMobile` scheme archives Release too (the Staging/DEV configuration is gone, since there is no DEV backend).

## 1. Blockers before the first submission

These will get the build rejected (or crash in review) until they are done.

**Still open (portal / owner actions only — all code blockers are resolved)**

| # | Guideline | What | Owner |
|---|---|---|---|
| 1 | 4.8 | The AuthKit sign-in page the app opens offers Google sign-in, so the app must also offer Sign in with Apple (or another login that meets 4.8). Enable the Apple provider in WorkOS AuthKit (section 2, item 5). | Owner (WorkOS) |
| 2 | 2.1 | A demo account that signs in with email and password, on a plan that includes Obvee, with sample meetings. | Owner |
| 3 | Signing | Apple Distribution certificate and App Store provisioning profiles (section 2). | Owner |
| 4 | Release | Open and verify the `develop` → `main` release PR after QA/device smoke testing before archiving for App Store Connect. | Owner |

**Done** (verified in code on `develop`)

- In-app account deletion (`Profile > Delete account`, PR #27, hardened in PR #33 to unregister push and end local session cleanly without flashing "Session expired").
- Hardening suite merged: Xcode 27.2 + warnings-as-errors (PR #31), recording/notification/Meetings list hardening (PR #32), instant cold launch, resilient token refresh, lazy mic/push permissions, background chat streaming, Flow & Obvee hardening (PR #33), Socket.IO system TLS trust (PR #36), and AuthKit callback fragment/route handling.

- Calendar and Contacts permission rows and the EventKit/Contacts code are gone, so nothing asks for that data.
- The Plan screen is read-only: no upgrade button, no billing link (`TeamAPI.billingPortal` has no callers).
- The separate "Continue with Google" button is gone; one "Sign in with Collabute" button opens AuthKit.
- Terms and Privacy Policy are links on the login screen; Profile has Support, Privacy Policy and Terms rows.
- A one-time voice consent sheet (`VoiceConsent`) runs before the first recording, Flow or Obvee use.
- The recording screen reminds people to tell everyone they're being recorded.
- The dead "Background audio", "Always-on Siri handoff" and "Increase contrast" toggles are gone.
- Flow's setup section explains every way in with plain steps (PR #20), and "Hey Obvee" works through Vocal
  Shortcuts with the bundled Talk to Obvee shortcut. Tested by the owner on an iPhone Air (Staging build 19).

## 2. One-time setup (Apple Developer portal and App Store Connect)

Only someone with the Account Holder or Admin role can do these.

1. **Identifiers** (Certificates, Identifiers & Profiles > Identifiers). Confirm all four exist; create them if not:
   - `com.collabute.mobile` with **Push Notifications** and **App Groups** (`group.com.collabute.mobile`).
   - `com.collabute.mobile.widgets` with **App Groups** (`group.com.collabute.mobile`).
   - `com.collabute.mobile.watchkitapp` (watchOS companion app).
   - `com.collabute.mobile.watchkitapp.widgets` (watchOS complications / Smart Stack widgets).
   - App Group `group.com.collabute.mobile`.
2. **Apple Distribution certificate.** This Mac has only Apple Development and Developer ID Application identities,
   so an App Store export fails today with "No profiles for 'com.collabute.mobile' were found". Either let Xcode create
   a cloud-managed distribution certificate (Xcode > Settings > Accounts, signed in as Admin/App Manager, then
   export with `-allowProvisioningUpdates`), or create an Apple Distribution certificate and install it.
3. **App Store provisioning profiles** for both bundle IDs. Automatic signing creates them on first export with
   `-allowProvisioningUpdates`; for manual signing create "App Store Connect" profiles for each and switch
   `CODE_SIGN_STYLE` in `project.yml`.
4. **APNs key.** Create an APNs auth key (.p8) if the gateway doesn't have one, and set on the **production**
   gateway: `APNS_TEAM_ID=T5BZXCGCW8`, `APNS_KEY_ID`, `APNS_KEY_PEM`, `APNS_BUNDLE_ID=com.collabute.mobile`, and
   `APNS_HOST=api.push.apple.com`. The gateway defaults to the sandbox host, which never delivers to TestFlight
   or App Store builds.
5. **Sign in with Apple** (for blocker 2): in WorkOS, enable the Apple provider for AuthKit and follow its setup
   (Services ID, Sign in with Apple key, domain verification). No app entitlement is needed while sign-in stays in
   the web session.
6. **App Store Connect app record** (Apps > + > New App): platform iOS, name "Collabute" (or the available variant),
   primary language English (U.S.), bundle ID `com.collabute.mobile`, SKU e.g. `collabute-ios`, full access.

7. **Bundled shortcuts.** `App/Resources/Flow to Clipboard.shortcut` and `App/Resources/Talk to Obvee.shortcut`
   are signed with `shortcuts sign --mode anyone` by the Apple ID signed in to the Mac that built them, and people
   see that signer when they add one. To re-sign with a company Apple ID, sign in to iCloud with it on a Mac, then
   for each file: unpack it (`aea decrypt` with the leaf certificate's public key, then `aa extract`), and run
   `shortcuts sign --mode anyone --input <unsigned> --output "<name>.shortcut"`. Each shortcut calls one App
   Intent by identifier (`com.collabute.mobile.DictateFlowIntent` + Copy to Clipboard, and
   `com.collabute.mobile.TalkToObveeIntent`), so renaming those intents breaks the shortcuts.

## 3. Build, archive and upload

Prerequisites: Xcode 27.2, XcodeGen 2.48, signed in to the team in Xcode.

1. Raise the build number in `project.yml` (`CURRENT_PROJECT_VERSION`) for every upload; raise
   `MARKETING_VERSION` for every new App Store version. Commit.
2. Run the gates:
   ```bash
   scripts/test.sh
   ```
3. Generate the project and archive the Release configuration:
   ```bash
   scripts/bootstrap.sh
   xcodebuild archive \
     -project CollabuteMobile.xcodeproj \
     -scheme "CollabuteMobile Production" \
     -configuration Release \
     -destination 'generic/platform=iOS' \
     -archivePath build/CollabuteMobile.xcarchive \
     -disableAutomaticPackageResolution
   ```
   The archive is signed with your Apple Development identity; that's expected. The export re-signs it.
4. Export and upload (signs with Apple Distribution, sets `aps-environment` to production, uploads dSYMs):
   ```bash
   xcodebuild -exportArchive \
     -archivePath build/CollabuteMobile.xcarchive \
     -exportPath build/export \
     -exportOptionsPlist docs/ExportOptions-AppStore.plist \
     -allowProvisioningUpdates
   ```
   Without an Xcode account session, add `-authenticationKeyPath`, `-authenticationKeyID` and
   `-authenticationKeyIssuerID` for an App Store Connect API key. The same can be done from Xcode's Organizer
   (Distribute App > App Store Connect > Upload).
5. Check the upload: `codesign -d --entitlements :- build/export/...` is not needed for upload, but in App Store
   Connect > TestFlight the build should appear "Processing" and then "Ready to Submit" without an ITMS email.
   If an email arrives about privacy manifests, usage strings or icons, fix it before submitting.

**Xcode Cloud** works the same way: `ci_scripts/ci_post_clone.sh` installs the pinned XcodeGen and generates the
project with the committed `Config/Package.resolved`. Create an archive workflow on the
`CollabuteMobile Production` scheme with "TestFlight and App Store" distribution, and set its environment to
Xcode 27.2 so it matches CI (Xcode Cloud's Xcode version lives in App Store Connect, not in the repo).

## 4. App Store Connect fields

| Field | Value |
|---|---|
| Name | Collabute |
| Subtitle (30 chars) | Your AI teammate for meetings (draft) |
| Category | Productivity (primary), Business (secondary) |
| Privacy Policy URL | https://collabute.ai/privacy-policy |
| Terms (EULA) | Standard Apple EULA, or https://collabute.ai/terms-and-conditions as a custom EULA |
| Support URL | https://collabute.ai/support (contact form and team@collabute.com) |
| Marketing URL | https://collabute.ai |
| Copyright | 2026 Collabute (owner to confirm the legal entity) |
| Price | Free. No in-app purchases. |
| Availability | Owner decision. Recording-consent laws differ by country. |
| Encryption | Answered in the build: `ITSAppUsesNonExemptEncryption = NO` (HTTPS/WSS only; SHA-256 for PKCE). |
| Content rights | The app shows content the user's workspace created and AI output; no third-party licensed content. |
| Age rating | Fill in the questionnaire honestly: no violence, sexual content, gambling, or unrestricted web browsing; the AI chat and Obvee generate text and speech. Expect a low rating; the owner submits it. |
| Screenshots | 6.9-inch iPhone (1320 x 2868 or 1290 x 2796), 3 to 10, taken from a Release build with the demo account. No iPad screenshots (iPhone-only app). |
| App Review contact | Owner's name, phone, email |

Draft description:

> Collabute is your proactive AI teammate, now on iPhone. Record a meeting and get a live transcript, a summary
> and the follow-ups that matter. Ask Collabute about any meeting or your whole workspace. Press the Action Button
> and dictate with Flow: your words are cleaned up and copied, ready to paste anywhere. Say "Hey Obvee" to talk to
> the voice assistant that knows your meetings. Everything syncs with Collabute on your desktop. A Collabute
> account is required.

## 5. App Privacy ("nutrition label") answers

Derived from what the app sends to the gateway (see the API calls under `Packages/*/Sources`) and from the
gateway's own use of the data, including server-side analytics in PostHog
(`collabute-gateway/src/intelligence/analytics/collabute-analytics.ts`). The same list is declared in
`App/Resources/PrivacyInfo.xcprivacy`. No data is used for tracking; no third-party advertising or tracking SDK is
in the app.

Do you or your third-party partners collect data from this app? **Yes.**

| Data type | Collected because | Linked to the user | Tracking | Purposes |
|---|---|---|---|---|
| Contact Info > Name | Account profile from sign-in | Yes | No | App Functionality |
| Contact Info > Email Address | Account sign-in | Yes | No | App Functionality |
| Identifiers > User ID | Account and workspace IDs; analytics distinct ID | Yes | No | App Functionality, Analytics |
| User Content > Audio Data | Meeting recordings, Flow dictation, Obvee voice | Yes | No | App Functionality |
| User Content > Photos or Videos | Images attached in chat | Yes | No | App Functionality |
| User Content > Other User Content | Chat messages, files attached in chat, meeting titles and edits, routines, transcripts | Yes | No | App Functionality |
| Usage Data > Product Interaction | Obvee usage metering, AI feature usage events | Yes | No | App Functionality, Analytics |

Not collected: location, contacts, health, financial info (billing is handled by Stripe on the web, not in the
app), browsing history, search history (meeting search queries are sent to answer the search, not stored),
sensitive info, diagnostics (no crash or performance SDK; Apple's own crash reports don't count), advertising data.

Two judgement calls for the owner and backend team:

- The APNs device token is sent to register for push. Apple's "Device ID" is meant for device-level identifiers
  such as the advertising identifier; a per-app push token is usually not declared. Declare "Device ID / App
  Functionality" if you want to be conservative.
- If PostHog LLM analytics on the gateway record prompt or response text, add "Other User Content > Analytics".

## 6. Review notes (draft)

Paste into App Review Information > Notes and update the account details.

> Collabute is the iPhone companion to the Collabute workspace (desktop and web). Sign-in is required because
> every screen shows the user's own workspace: meetings, transcripts, chats.
>
> Demo account: tap "Sign in with Collabute", enter **[email]**, choose password, enter **[password]**. The
> account is on the Pro plan and has sample meetings, so every feature works.
>
> What to try:
> 1. Meetings tab: open a meeting for its summary, transcript and chat. The Record tab records a new meeting;
>    the transcript appears live and the meeting is summarised when you stop.
> 2. Collabute tab (chat): ask "What did we decide in the last meeting?"
> 3. Flow tab: tap to dictate; the cleaned-up text is copied to the clipboard. Flow is also available as an App
>    Shortcut, a Control Center control and the Action Button. The "Start from anywhere" cards on the Flow tab
>    show how to set each one up.
> 4. Obvee: the voice button in the Collabute tab's composer starts a spoken conversation with the assistant.
>    The "Hey Obvee" card shows how to start it by voice with iOS Vocal Shortcuts (Settings > Accessibility >
>    Vocal Shortcuts) and the bundled "Talk to Obvee" shortcut. The app never listens for a wake word itself.
>
> Background audio: recording a meeting, Flow and Obvee keep using the microphone while the screen is locked or
> another app is in front, so a meeting keeps being captured when the phone sleeps. Flow and Obvee show a Live
> Activity while the microphone is on, with a Stop button. The background audio mode is used only while a
> recording, Flow or Obvee session that the user started is running.
>
> Microphone audio is sent to Collabute's servers and its AI providers to transcribe and answer; the app asks for
> consent before the first use. Plans are purchased on collabute.ai; the app has no purchase flow and no links to one.
> Accounts can be deleted in Profile > Delete account.

The sentence about deleting accounts is only true once blocker 1 is done.

## 7. Before you press Submit

- [ ] Section 1 blockers closed and verified on a Release build against production.
- [ ] PRs #19 and #20 merged; the archive is built from `main`.
- [ ] Release build installed from TestFlight and smoke-tested on a physical iPhone: sign in, record (also with the
      screen locked), Flow from the Action Button and Control Center, "Hey Obvee", tapping outside the chat box
      closes the keyboard, push notification arrives, sign out, delete account.
- [ ] Also open the app on an iPad from TestFlight: App Review runs iPhone-only apps on iPad in compatibility mode.
- [ ] Demo account signs in with a password from a fresh install and has Pro + sample data.
- [ ] Privacy Policy and Support URLs load; the privacy policy covers audio recording, AI processing and the AI
      providers used.
- [ ] App Privacy answers in App Store Connect match section 5.
- [ ] Screenshots from the current UI, no debug data.
- [ ] Build number is higher than any previous upload.

## 8. What was verified in this repository (2026-11-14)

- The owner ran Staging build 19 (`feat/flow-anywhere-cards` + `fix/chat-keyboard-dismiss`) on an iPhone Air:
  the Flow cards render, and "Hey Obvee" set up through Vocal Shortcuts opens Obvee.

- `CollabuteMobile Production` builds in Release for the simulator, and `xcodebuild archive` for
  `generic/platform=iOS` succeeds with the local Apple Development identity. The archive has dSYMs for the app and
  widget, the production URLs, version 1.0.0 (19), and none of the `CB_DEV_*` hooks.
- Exporting for App Store Connect fails only on signing assets (section 2, items 2 and 3).
- The app binary imports no required-reason API symbol other than `NSUserDefaults`; Starscream ships its own
  privacy manifest; socket.io-client-swift has none and needs none.
- App icon: 1024 x 1024, RGB, no alpha, with dark and tinted variants.
