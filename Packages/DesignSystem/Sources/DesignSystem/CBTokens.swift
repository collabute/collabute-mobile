import SwiftUI
import UIKit

/// Colours from the desktop app's themes (`src/renderer/index.css` in
/// collabute-desktop): night (a near-black canvas, pearl ink, lavender
/// accent) and paper (lavender-grey paper, plum ink, deep violet accent).
/// Every token follows the colour scheme, and Increase Contrast strengthens
/// the secondary inks and lines. Text tokens hold WCAG AA (4.5:1) on
/// `bg`, `card` and `secondary` in both schemes.
public enum CBColors {
    // Surfaces
    public static let bg        = Color.cb(dark: 0x0d0d0d, light: 0xf4f0f6)
    public static let bgElev    = Color.cb(dark: 0x111111, light: 0xece6ef)
    public static let card      = Color.cb(dark: 0x141414, light: 0xfbf9fc)
    public static let cardElev  = Color.cb(dark: 0x1a191d, light: 0xffffff)
    public static let secondary = Color.cb(dark: 0x1c1b20, light: 0xebe5ee)

    // Ink
    public static let fg          = Color.cb(dark: 0xefe8f2, light: 0x2b2333)
    public static let fgSoft      = Color.cb(dark: 0xefe8f2, light: 0x2b2333, opacity: 0.86, contrastOpacity: 1)
    public static let muted       = Color.cb(dark: 0xa39ea6, light: 0x645a6c, darkContrast: 0xc4bec8, lightContrast: 0x4a4152)
    public static let mutedStrong = Color.cb(dark: 0xc4bec8, light: 0x4a4152, darkContrast: 0xddd7e0, lightContrast: 0x362f3d)

    // Lines
    public static let hair       = Color.cb(dark: 0xefe8f2, light: 0x2b2333, opacity: 0.07, contrastOpacity: 0.2)
    public static let hairStrong = Color.cb(dark: 0x26252a, light: 0xe2dae6, darkContrast: 0x45434c, lightContrast: 0xb9adc1)

    // Accent: lavender at night, deep violet on paper, with the ink for text on it.
    public static let accent     = Color.cb(dark: 0xb4a5f5, light: 0x6b3fa0)
    public static let accentSoft = Color.cb(dark: 0xb4a5f5, light: 0x6b3fa0, opacity: 0.14, contrastOpacity: 0.24)
    public static let onAccent   = Color.cb(dark: 0x17122a, light: 0xffffff)

    // Status
    public static let record      = Color.cb(dark: 0xef4444, light: 0xdc2626)
    public static let destructive = Color.cb(dark: 0xf07872, light: 0xc23930)
    public static let success     = CBTones.mint
    public static let warning     = CBTones.sand
    public static let purple      = CBTones.lilac

    // Brand ink used on the landscapes (collabute.ai plum and pearl). These
    // sit on photographs, so they don't follow the colour scheme.
    public static let plum  = Color(hex: 0x3d3446)
    public static let pearl = Color(hex: 0xf6efe6)
}

/// Desktop's speaker and intent tones: pastel on the night canvas, deep on
/// paper, all readable as text on their own canvas.
public enum CBTones {
    public static let lavender = Color.cb(dark: 0xb4a5f5, light: 0x6b3fa0)
    public static let mint     = Color.cb(dark: 0x86d6a8, light: 0x1f7a4a)
    public static let peach    = Color.cb(dark: 0xf3b88a, light: 0xa8551c)
    public static let sky      = Color.cb(dark: 0x9cc4ee, light: 0x2b5f99)
    public static let rose     = Color.cb(dark: 0xf0a3bf, light: 0xa83a63)
    public static let sand     = Color.cb(dark: 0xe6cf8f, light: 0x85681a)
    public static let lilac    = Color.cb(dark: 0xd6a8f0, light: 0x8a3fb0)
    public static let teal     = Color.cb(dark: 0x8fd3cf, light: 0x1e7470)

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
    // Computed so the display sizes follow the current Dynamic Type setting.
    public static var largeTitle: Font { Font.cbDisplay(size: 34, weight: .medium) }
    public static var title: Font { Font.cbDisplay(size: 26, weight: .medium) }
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

extension Color {
    /// A token that resolves per trait collection: light or dark, and the
    /// Increase Contrast variant when one is given.
    static func cb(
        dark: UInt32,
        light: UInt32,
        darkContrast: UInt32? = nil,
        lightContrast: UInt32? = nil,
        opacity: Double = 1,
        contrastOpacity: Double? = nil
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let isDark = traits.userInterfaceStyle != .light
            let hex = isDark ? (high ? darkContrast ?? dark : dark) : (high ? lightContrast ?? light : light)
            return UIColor(hex: hex, alpha: high ? contrastOpacity ?? opacity : opacity)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: alpha
        )
    }
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xff) / 255.0
        let g = Double((hex >>  8) & 0xff) / 255.0
        let b = Double( hex        & 0xff) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
