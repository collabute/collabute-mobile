import SwiftUI
import Testing
import UIKit
@testable import DesignSystem

@Suite struct CBTokensTests {
    private static func luminance(_ color: Color, _ traits: UITraitCollection) -> Double {
        let ui = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ c: CGFloat) -> Double {
            let c = Double(c)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private static func contrast(_ ink: Color, on surface: Color, _ traits: UITraitCollection) -> Double {
        let a = luminance(ink, traits), b = luminance(surface, traits)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static let schemes: [UITraitCollection] = [
        UITraitCollection(userInterfaceStyle: .dark),
        UITraitCollection(userInterfaceStyle: .light),
        UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .dark), UITraitCollection(accessibilityContrast: .high)]),
        UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(accessibilityContrast: .high)]),
    ]

    @Test(arguments: schemes)
    func textTokensMeetWCAGAAOnEverySurface(traits: UITraitCollection) {
        let inks: [(String, Color)] = [
            ("fg", CBColors.fg), ("muted", CBColors.muted), ("mutedStrong", CBColors.mutedStrong),
            ("accent", CBColors.accent), ("destructive", CBColors.destructive),
            ("success", CBColors.success), ("sky", CBTones.sky), ("lavender", CBTones.lavender),
        ]
        let surfaces: [(String, Color)] = [("bg", CBColors.bg), ("card", CBColors.card), ("cardElev", CBColors.cardElev)]
        for (inkName, ink) in inks {
            for (surfaceName, surface) in surfaces {
                let ratio = Self.contrast(ink, on: surface, traits)
                #expect(ratio >= 4.5, "\(inkName) on \(surfaceName): \(ratio)")
            }
        }
    }

    @Test(arguments: schemes)
    func warningAndMutedReadOnSecondaryAndBg(traits: UITraitCollection) {
        #expect(Self.contrast(CBColors.warning, on: CBColors.bg, traits) >= 4.5)
        #expect(Self.contrast(CBColors.muted, on: CBColors.secondary, traits) >= 4.5)
    }

    @Test(arguments: schemes)
    func filledButtonsKeepTheirInk(traits: UITraitCollection) {
        #expect(Self.contrast(CBColors.bg, on: CBColors.fg, traits) >= 7)
        #expect(Self.contrast(CBColors.onAccent, on: CBColors.accent, traits) >= 4.5)
    }

    @Test func increaseContrastStrengthensSecondaryInk() {
        let normal = UITraitCollection(userInterfaceStyle: .light)
        let high = UITraitCollection(traitsFrom: [normal, UITraitCollection(accessibilityContrast: .high)])
        #expect(Self.contrast(CBColors.muted, on: CBColors.bg, high) > Self.contrast(CBColors.muted, on: CBColors.bg, normal))
    }
}

@Suite struct CBFontsTests {
    @Test func bundledFontsRegisterAndResolveByName() {
        #expect(CBFonts.registered)
        for name in CBFonts.names where name != "Fraunces" {
            #expect(UIFont(name: name, size: 15) != nil, "\(name)")
        }
        #expect(CBFonts.fraunces(size: 34, weight: .medium).familyName == "Fraunces")
    }

    @Test(arguments: [
        (CGFloat(34), Font.TextStyle.largeTitle), (26, .title), (22, .title2), (20, .title3),
        (17, .body), (16, .callout), (15, .subheadline), (14, .subheadline), (13, .footnote),
        (12, .caption), (11, .caption2), (9, .caption2),
    ])
    func sizesFollowTheNearestTextStyle(size: CGFloat, style: Font.TextStyle) {
        #expect(CBFonts.textStyle(for: size) == style)
    }

    @Test func displaySizeIsCapped() {
        let capped = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 34, compatibleWith: CBFonts.displayCap)
        #expect(CBFonts.scaledDisplaySize(34) <= capped)
        #expect(CBFonts.scaledDisplaySize(34) >= 34 * 0.8)
    }

    @Test func pillButtonsNameTheirSymbols() {
        #expect(GlassPillButton.defaultLabel(for: "magnifyingglass") == "Search")
        #expect(GlassPillButton.defaultLabel(for: "bell.fill") == "Notifications")
        #expect(GlassPillButton.defaultLabel(for: "chevron.left") == "Back")
        #expect(GlassPillButton.defaultLabel(for: "sparkles") == "Sparkles")
    }
}
