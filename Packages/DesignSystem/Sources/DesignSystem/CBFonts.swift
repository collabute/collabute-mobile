import CoreText
import SwiftUI
import UIKit

/// Registers the bundled fonts (Geist, Geist Mono, Fraunces; all SIL OFL, see
/// `Resources/Fonts/*-OFL.txt`) with the process the first time a font helper runs.
enum CBFonts {
    static let names = [
        "Geist-Regular", "Geist-Medium", "Geist-SemiBold", "Geist-Bold",
        "GeistMono-Regular", "GeistMono-Medium", "GeistMono-SemiBold",
        "Fraunces",
    ]

    static let registered: Bool = {
        var ok = true
        for name in names {
            guard let url = Bundle.module.url(forResource: name, withExtension: "ttf") else {
                ok = false
                continue
            }
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered is fine (previews register twice).
                error?.release()
            }
        }
        return ok
    }()

    static func geistName(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return "Geist-Bold"
        case .semibold:             return "Geist-SemiBold"
        case .medium:               return "Geist-Medium"
        default:                    return "Geist-Regular"
        }
    }

    static func geistMonoName(_ weight: Font.Weight) -> String {
        switch weight {
        case .semibold, .bold, .heavy, .black: return "GeistMono-SemiBold"
        case .medium:                          return "GeistMono-Medium"
        default:                               return "GeistMono-Regular"
        }
    }

    static func numericWeight(_ weight: Font.Weight) -> CGFloat {
        switch weight {
        case .ultraLight: return 200
        case .thin:       return 250
        case .light:      return 300
        case .medium:     return 500
        case .semibold:   return 600
        case .bold:       return 700
        case .heavy:      return 800
        case .black:      return 900
        default:          return 400
        }
    }

    /// The system text style whose Large size is nearest `size`, so a custom
    /// font scales with Dynamic Type the way that style does.
    static func textStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case 31...:      return .largeTitle
        case 25..<31:    return .title
        case 21..<25:    return .title2
        case 18.5..<21:  return .title3
        case 16.5..<18.5: return .body
        case 15.5..<16.5: return .callout
        case 14..<15.5:  return .subheadline
        case 12.5..<14:  return .footnote
        case 11.5..<12.5: return .caption
        default:         return .caption2
        }
    }

    static func uiTextStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle:  return .largeTitle
        case .title:       return .title1
        case .title2:      return .title2
        case .title3:      return .title3
        case .headline:    return .headline
        case .callout:     return .callout
        case .subheadline: return .subheadline
        case .footnote:    return .footnote
        case .caption:     return .caption1
        case .caption2:    return .caption2
        default:           return .body
        }
    }

    /// Display sizes stop growing at this category: a 34 pt headline at AX5
    /// would no longer fit a single word on a phone.
    static let displayCap = UITraitCollection(preferredContentSizeCategory: .accessibilityMedium)

    /// `size` scaled for the app's current content size, as the matching
    /// text style would be, capped at `displayCap`.
    static func scaledDisplaySize(_ size: CGFloat) -> CGFloat {
        let metrics = UIFontMetrics(forTextStyle: uiTextStyle(textStyle(for: size)))
        return min(metrics.scaledValue(for: size), metrics.scaledValue(for: size, compatibleWith: displayCap))
    }

    /// Fraunces is a variable font: set weight and optical size on its axes.
    static func fraunces(size: CGFloat, weight: Font.Weight) -> UIFont {
        let wght: Int = 0x7767_6874 // 'wght'
        let opsz: Int = 0x6f70_737a // 'opsz'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "Fraunces",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [
                wght: numericWeight(weight),
                opsz: min(max(size, 9), 144),
            ],
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}

public extension Font {
    /// UI text in Geist. Scales with Dynamic Type like the system text style
    /// nearest `size` (15 pt follows .subheadline, 17 pt .body, and so on).
    static func cb(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        return .custom(CBFonts.geistName(weight), size: size, relativeTo: CBFonts.textStyle(for: size))
    }

    /// Display text (screen titles, hero lines) in Fraunces. Fraunces weights
    /// are variable-font axes SwiftUI can't scale, so the size is resolved for
    /// the current Dynamic Type setting when the font is made, up to a cap.
    static func cbDisplay(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        let scaled = CBFonts.scaledDisplaySize(size)
        return Font(CBFonts.fraunces(size: scaled, weight: weight))
    }

    /// Times, durations and IDs in Geist Mono. Scales with Dynamic Type.
    static func cbMono(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        return .custom(CBFonts.geistMonoName(weight), size: size, relativeTo: CBFonts.textStyle(for: size))
    }
}
