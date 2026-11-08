import SwiftUI

/// Colours from the desktop app's night theme (`src/renderer/index.css` in
/// collabute-desktop), which matches collabute.ai: a near-black canvas, pearl
/// ink and a lavender accent.
public enum CBColors {
    // Surfaces
    public static let bg       = Color(hex: 0x0d0d0d)
    public static let bgElev   = Color(hex: 0x111111)
    public static let card     = Color(hex: 0x141414)
    public static let cardElev = Color(hex: 0x1a191d)
    public static let secondary = Color(hex: 0x1c1b20)

    // Ink
    public static let fg          = Color(hex: 0xefe8f2)
    public static let fgSoft      = Color(hex: 0xefe8f2, opacity: 0.86)
    public static let muted       = Color(hex: 0xa39ea6)
    public static let mutedStrong = Color(hex: 0xc4bec8)

    // Lines
    public static let hair       = Color(hex: 0xefe8f2, opacity: 0.07)
    public static let hairStrong = Color(hex: 0x26252a)

    // Accent: lavender, with dark ink for text on a lavender fill.
    public static let accent     = Color(hex: 0xb4a5f5)
    public static let accentSoft = Color(hex: 0xb4a5f5, opacity: 0.14)
    public static let onAccent   = Color(hex: 0x17122a)

    // Status
    public static let record      = Color(hex: 0xef4444)
    public static let destructive = Color(hex: 0xf07872)
    public static let success     = CBTones.mint
    public static let warning     = CBTones.sand
    public static let purple      = CBTones.lilac

    // Brand ink used on the landscapes (collabute.ai plum and pearl).
    public static let plum  = Color(hex: 0x3d3446)
    public static let pearl = Color(hex: 0xf6efe6)
}

/// Desktop's speaker and intent tones: pastel, all readable on the night canvas.
public enum CBTones {
    public static let lavender = Color(hex: 0xb4a5f5)
    public static let mint     = Color(hex: 0x86d6a8)
    public static let peach    = Color(hex: 0xf3b88a)
    public static let sky      = Color(hex: 0x9cc4ee)
    public static let rose     = Color(hex: 0xf0a3bf)
    public static let sand     = Color(hex: 0xe6cf8f)
    public static let lilac    = Color(hex: 0xd6a8f0)
    public static let teal     = Color(hex: 0x8fd3cf)

    /// Transcript speaker colours in desktop order; "me" uses `CBColors.pearl`.
    public static let speakers: [Color] = [lavender, mint, peach, sky, rose, sand, lilac, teal]
}

/// Desktop radii: small 8, control 10, panel 14, dialog 18.
public enum CBRadius {
    public static let xs: CGFloat = 8
    public static let s:  CGFloat = 10
    public static let m:  CGFloat = 14
    public static let l:  CGFloat = 18
    public static let xl: CGFloat = 22
    public static let pill: CGFloat = 999
}

/// One 4-point grid. `page` is the horizontal gutter every screen shares.
public enum CBSpacing {
    public static let xs: CGFloat = 4
    public static let s:  CGFloat = 8
    public static let m:  CGFloat = 12
    public static let l:  CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let page: CGFloat = 20
}

/// Geist for UI, Fraunces for display moments, Geist Mono for times and IDs.
public enum CBTypography {
    public static let largeTitle = Font.cbDisplay(size: 34, weight: .medium)
    public static let title      = Font.cbDisplay(size: 26, weight: .medium)
    public static let title3     = Font.cb(size: 20, weight: .semibold)
    public static let headline   = Font.cb(size: 16, weight: .semibold)
    public static let body       = Font.cb(size: 15)
    public static let callout    = Font.cb(size: 14)
    public static let subhead    = Font.cb(size: 13)
    public static let footnote   = Font.cb(size: 12)
    public static let caption    = Font.cb(size: 11, weight: .medium)
    public static let tag        = Font.cb(size: 10, weight: .semibold)
    public static let mono       = Font.cbMono(size: 12)
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xff) / 255.0
        let g = Double((hex >>  8) & 0xff) / 255.0
        let b = Double( hex        & 0xff) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
