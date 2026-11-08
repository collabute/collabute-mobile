import SwiftUI
import UIKit

/// Part of the day, which picks the landscape lighting (same scenes as the
/// desktop Home: `src/renderer/features/home/components/home-landscape.tsx`).
public enum CBDayPhase: String, CaseIterable, Sendable {
    case dawn, morning, afternoon, evening, night

    public static func current(_ date: Date = .now, calendar: Calendar = .current) -> CBDayPhase {
        switch calendar.component(.hour, from: date) {
        case 5..<7:   return .dawn
        case 7..<12:  return .morning
        case 12..<17: return .afternoon
        case 17..<20: return .evening
        default:      return .night
        }
    }

    /// Ink for text sitting on the sky, picked from each photo.
    public var ink: Color {
        switch self {
        case .morning: return Color(hex: 0x1d2b3f)
        case .night:   return CBColors.fg
        default:       return CBColors.plum
        }
    }

    public var inkMuted: Color { ink.opacity(0.74) }

    /// Text on a button filled with `ink`.
    public var onInk: Color { self == .night ? CBColors.bg : CBColors.pearl }

    /// Vertical focus of the photo (0 top … 1 bottom), as on desktop.
    var focusY: CGFloat {
        switch self {
        case .dawn:      return 0.74
        case .evening:   return 0.66
        case .night:     return 0.70
        default:         return 0.68
        }
    }

    var image: UIImage? {
        guard let url = Bundle.module.url(forResource: "landscape-\(rawValue)", withExtension: "heic") else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }
}

/// The lavender field: a full-bleed landscape for the current part of the day.
/// The bottom melts into the canvas so content can sit below it.
public struct CBLandscape: View {
    let phase: CBDayPhase
    let fade: Bool

    public init(phase: CBDayPhase = .current(), fade: Bool = true) {
        self.phase = phase
        self.fade = fade
    }

    public var body: some View {
        GeometryReader { geo in
            if let image = phase.image {
                let scale = max(geo.size.width / image.size.width, geo.size.height / image.size.height)
                let w = image.size.width * scale
                let h = image.size.height * scale
                Image(uiImage: image)
                    .resizable()
                    .frame(width: w, height: h)
                    .offset(
                        x: (geo.size.width - w) / 2,
                        y: (geo.size.height - h) * phase.focusY
                    )
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
            } else {
                CBColors.cardElev
            }
        }
        .overlay(alignment: .bottom) {
            if fade {
                LinearGradient(
                    colors: [CBColors.bg.opacity(0), CBColors.bg],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 120)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("Landscapes") {
    ScrollView {
        VStack(spacing: 0) {
            ForEach(CBDayPhase.allCases, id: \.self) { phase in
                CBLandscape(phase: phase)
                    .frame(height: 260)
                    .overlay(alignment: .topLeading) {
                        Text("Good \(phase.rawValue)")
                            .font(CBTypography.largeTitle)
                            .foregroundStyle(phase.ink)
                            .padding(CBSpacing.page)
                    }
            }
        }
    }
    .background(CBColors.bg)
    .preferredColorScheme(.dark)
}
