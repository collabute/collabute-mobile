# Collabute Mobile theme

Source of truth: `Packages/DesignSystem/Sources/DesignSystem/CBTokens.swift` and `CBMotion.swift`.

## Current rendered palette

| Token | Value | Role |
| --- | --- | --- |
| bg | #1a1a1a | screen background |
| bgElev | #202020 | raised chrome |
| card | #232323 | card/sheet surface |
| cardElev | #262626 | pressed/raised card |
| fg | #e7e7e7 | primary text |
| fgSoft | #c8c8c8 | body text |
| muted | #8a8a8e | secondary labels |
| mutedStrong | #a8a8a8 | section labels |
| hair | rgba(255,255,255,0.06) | subtle divider |
| hairStrong | rgba(255,255,255,0.10) | stronger divider |
| accent | #217ce5 | primary action |
| accentSoft | rgba(33,124,229,0.12) | selected/action fill |
| record | #ef4444 | capture/destructive emphasis |
| success | #22c55e | ready/success |
| warning | #f59e0b | processing/warning |
| purple | #a78bfa | secondary AI accent |

The current code exposes system/light/dark appearance selection, but these tokens are fixed dark colors. Reproduction drafts must reflect the current dark rendering. Improvement drafts may make the tokens semantic and adaptive without changing the Collabute brand palette.

## Typography

SF Pro/system. Current token sizes: 32 bold large title; 24 bold title; 22 bold title 3; 17 semibold headline; 15 body; 14 callout; 13 subhead; 12 footnote; 11 semibold caption; 10 bold expanded tag. New work should retain visual hierarchy while using Dynamic Type-compatible semantic/scaled styles.

## Geometry

- Radius: 8, 14, 18, 22, 28, capsule.
- Spacing: 4, 8, 14, 20, 28.
- Glass navigation circle: visually 38 points; effective hit target must be 44 points.
- Borders: 0.5 point, low-opacity white.
- Shadows: restrained; primarily used for floating AI/composer chrome.

## Native material constraint

Navigation and primary interactive chrome must use Apple Liquid Glass on iOS 26. Production uses native SwiftUI `TabView`, toolbars, sheets, and `.glassEffect`; no third-party material or custom opaque tab bar may replace them. Review HTML should approximate the translucency, specular edge, background sampling, and floating separation clearly enough that the intent is visible.

## Motion

Short press/selection transitions use approximately 180–250 ms. Settling/state transitions use approximately 300–350 ms. Skeletons pulse subtly. Reduce Motion must disable infinite decorative movement and replace spring-heavy transitions with fades.

## Icon and asset rules

Use SF Symbols for interface actions. Keep the real AppIcon and provider logos from `App/Resources/Assets.xcassets`. Never substitute brand provider logos with generic colored circles in implementation.
