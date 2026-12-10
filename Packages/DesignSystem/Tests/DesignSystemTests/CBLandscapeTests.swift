import Testing
@testable import DesignSystem

@Suite struct CBLandscapeTests {
    @Test func decodesDownToTheScreensLongSide() throws {
        let image = try #require(CBLandscapeImages.decode(.night, maxPixelSize: 1334))
        #expect(max(image.size.width, image.size.height) == 1334)
        #expect(image.size.width > image.size.height)
    }

    @Test func neverUpscalesPastTheSource() throws {
        let image = try #require(CBLandscapeImages.decode(.morning, maxPixelSize: 4000))
        #expect(image.size.width == 2560)
        #expect(try #require(CBLandscapeImages.decode(.dawn, maxPixelSize: nil)).size.width == 2560)
    }

    @Test func everyPartOfTheDayHasAPhoto() {
        for phase in CBDayPhase.allCases {
            #expect(CBLandscapeImages.decode(phase, maxPixelSize: 200) != nil, "\(phase)")
        }
    }
}
