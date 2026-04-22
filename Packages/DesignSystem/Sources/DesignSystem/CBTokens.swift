import SwiftUI

public enum CBColors {
    public static let bg       = Color(hex: 0x1a1a1a)
    public static let bgElev   = Color(hex: 0x202020)
    public static let card     = Color(hex: 0x232323)
    public static let cardElev = Color(hex: 0x262626)
    public static let fg       = Color(hex: 0xe7e7e7)
    public static let fgSoft   = Color(hex: 0xc8c8c8)
    public static let muted    = Color(hex: 0x8a8a8e)
    public static let mutedStrong = Color(hex: 0xa8a8a8)
    public static let hair       = Color.white.opacity(0.06)
    public static let hairStrong = Color.white.opacity(0.10)
    public static let accent     = Color(hex: 0x217ce5)
    public static let accentSoft = Color(hex: 0x217ce5).opacity(0.12)
    public static let record     = Color(hex: 0xef4444)
    public static let success    = Color(hex: 0x22c55e)
    public static let warning    = Color(hex: 0xf59e0b)
    public static let purple     = Color(hex: 0xa78bfa)
}

public enum CBRadius {
    public static let xs: CGFloat = 8
    public static let s:  CGFloat = 14
    public static let m:  CGFloat = 18
    public static let l:  CGFloat = 22
    public static let xl: CGFloat = 28
    public static let pill: CGFloat = 999
}

public enum CBSpacing {
    public static let xs: CGFloat = 4
    public static let s:  CGFloat = 8
    public static let m:  CGFloat = 14
    public static let l:  CGFloat = 20
    public static let xl: CGFloat = 28
}

public enum CBTypography {
    public static let largeTitle = Font.system(size: 32, weight: .bold).width(.standard)
    public static let title      = Font.system(size: 24, weight: .bold)
    public static let title3     = Font.system(size: 22, weight: .bold)
    public static let headline   = Font.system(size: 17, weight: .semibold)
    public static let body       = Font.system(size: 15)
    public static let callout    = Font.system(size: 14)
    public static let subhead    = Font.system(size: 13)
    public static let footnote   = Font.system(size: 12)
    public static let caption    = Font.system(size: 11, weight: .semibold)
    public static let tag        = Font.system(size: 10, weight: .bold).width(.expanded)
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xff) / 255.0
        let g = Double((hex >>  8) & 0xff) / 255.0
        let b = Double( hex        & 0xff) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
