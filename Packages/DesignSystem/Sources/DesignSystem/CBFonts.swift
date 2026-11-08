import CoreText
import SwiftUI
import UIKit

/// Registers the bundled fonts (Geist, Geist Mono, Fraunces; all SIL OFL, see
/// `Resources/Fonts/*-OFL.txt`) with the process the first time a font helper runs.
enum CBFonts {
    static let registered: Bool = {
        let names = [
            "Geist-Regular", "Geist-Medium", "Geist-SemiBold", "Geist-Bold",
            "GeistMono-Regular", "GeistMono-Medium", "GeistMono-SemiBold",
            "Fraunces",
        ]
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
    /// UI text in Geist. Fixed size, like the `.system(size:)` calls it replaces.
    static func cb(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        return .custom(CBFonts.geistName(weight), fixedSize: size)
    }

    /// Display text (screen titles, hero lines) in Fraunces.
    static func cbDisplay(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        return Font(CBFonts.fraunces(size: size, weight: weight))
    }

    /// Times, durations and IDs in Geist Mono.
    static func cbMono(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = CBFonts.registered
        return .custom(CBFonts.geistMonoName(weight), fixedSize: size)
    }
}
