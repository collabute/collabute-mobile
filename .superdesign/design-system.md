# Collabute Mobile — Design System

**Platform target:** SwiftUI iOS 26+, iPhone portrait. Mockups are HTML for review only and approved designs are implemented as native SwiftUI. Design at iPhone Pro width (393pt). The current visual tokens render dark; the app exposes light/system settings, so improvement drafts must make the palette semantic without inventing a different brand.

## Frame

- Mock inside an iPhone-shaped frame, **393 × 852 px** content area, dark ambient background.
- Status bar: time `9:41` left, battery/wifi/cell icons right. Dynamic Island represented as a black pill.
- Bottom safe-area inset: ~34px.

## Color tokens (dark mode)

| Token            | Hex         | Use                                                |
| ---------------- | ----------- | -------------------------------------------------- |
| `bg`             | `#1a1a1a`   | Screen background                                  |
| `bgElev`         | `#202020`   | Slightly raised area                               |
| `card`           | `#232323`   | Card / sheet                                       |
| `cardElev`       | `#262626`   | Hover / pressed card                               |
| `fg`             | `#e7e7e7`   | Primary text                                       |
| `fgSoft`         | `#c8c8c8`   | Body text                                          |
| `muted`          | `#8a8a8e`   | Secondary text, timestamps                         |
| `mutedStrong`    | `#a8a8a8`   | Tertiary headings                                  |
| `hair`           | `rgba(255,255,255,0.06)` | 0.5px hairline dividers              |
| `hairStrong`     | `rgba(255,255,255,0.10)` | Stronger borders                     |
| `accent`         | `#217ce5`   | Primary action (blue)                              |
| `accentSoft`     | `rgba(33,124,229,0.12)` | Accent fill                            |
| `record`         | `#ef4444`   | Recording indicator                                |
| `success`        | `#22c55e`   | Ready/completed dot                                |
| `warning`        | `#f59e0b`   | Processing dot                                     |
| `purple`         | `#a78bfa`   | Secondary accent                                   |

## Type

- System font (SF Pro). All sizes are SwiftUI `.system(size:)` values — render in HTML at the same px.
- Title 24/700, tracking -0.5
- Section caption 11/700, tracking +0.5, color `muted`, ALL CAPS
- Speaker name 13/600 white
- Body / transcript text 14/400 `fgSoft`, line-height 1.45
- Timestamp 10/400 `muted`, tabular-nums
- Tab label 13/600

## Radii / spacing

- Radii: xs 8, s 14, m 18, l 22, xl 28, pill 999
- Spacing: xs 4, s 8, m 14, l 20, xl 28

## Recurring components

- **Non-negotiable native navigation:** All production navigation is SwiftUI/iOS 26 native Apple Liquid Glass. The bottom `TabView`, top navigation actions, sheets, docked assistant controls, and any Inbox entry point must use system `Tab`, `ToolbarItem`, material, and `.glassEffect` behavior. Never replace navigation with a flat opaque custom bar. HTML drafts must visibly approximate translucent, refractive, edge-highlighted Liquid Glass while remaining only a review proxy for the native implementation.
- **Top bar:** glass pill buttons (44px circles, `bgElev` fill, `hairStrong` 0.5px border) with chevron-left on the left, share + ellipsis on the right.
- **Status row:** small dot (success/warning) + 11/700 caps label + tracking.
- **Avatar:** 32px circle with initial letter, deterministic color seeded from name. Stroke-less.
- **Tab bar:** flat text tabs, active tab gets a 2px `accent` underline.
- **Glass surface:** `card` fill, 0.5px `hair` border, radius m/l, no shadow.
- **AI dock pill (bottom):** glass surface containing `Ask about this meeting…` placeholder + 30px circular accent send button. Sits above the bottom tab bar with a soft drop shadow.
- **Bottom tab bar (icons + label):** Current shell has Collabute (sparkles), Meetings (waveform), a center Record action, Tasks (check-circle), and Profile (person-circle). Preserve these destinations in a floating/translucent native Liquid Glass tab surface. Inbox should prefer a badged top glass action beside the profile/avatar or an embedded glass notification stack rather than flattening/replacing the native tab treatment.

## Visual language

- "Quiet, premium" — heavy use of dark surfaces, very low-contrast borders, generous negative space.
- No gradients except an occasional subtle accent glow.
- Animations are easeInOut 200–350 ms. Skeletons are subtle pulses.
- Iconography: SF Symbols (use Lucide / Phosphor as HTML stand-ins).

## Screen in scope: Meeting Detail → Transcript tab

Header: back / share / more, status dot ("READY"), big title, avatar stack + meeting time + duration. Tabs: Summary | **Transcript** | Tasks. Body: list of transcript segments with `Avatar + speaker name + start time + paragraph`. The current production screen renders one row per segment, which fragments short utterances ("Hi.", "Can you hear me?", "My name is", "Fergus") into many tiny rows. The redesign should fix that.
