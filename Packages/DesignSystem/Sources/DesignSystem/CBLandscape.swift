import ImageIO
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
        case .night:   return Color(hex: 0xefe8f2)
        default:       return CBColors.plum
        }
    }

    public var inkMuted: Color { ink.opacity(0.74) }

    /// Text on a button filled with `ink`.
    public var onInk: Color { self == .night ? Color(hex: 0x0d0d0d) : CBColors.pearl }

    /// Vertical focus of the photo (0 top … 1 bottom), as on desktop.
    var focusY: CGFloat {
        switch self {
        case .dawn:      return 0.74
        case .evening:   return 0.66
        case .night:     return 0.70
        default:         return 0.68
        }
    }
}

/// Each photo is a 2560 × 1428 HEIC. It is decoded off the main thread with
/// ImageIO, no larger than the screen's long side in pixels, and only the
/// part of the day on screen is kept.
@MainActor
public enum CBLandscapeImages {
    private static var cached: (phase: CBDayPhase, image: UIImage)?
    private static var loading: (phase: CBDayPhase, task: Task<UIImage?, Never>)?
    private static var maxPixelSize: Int?
    private static var sceneObserver: (any NSObjectProtocol)?

    /// Starts decoding the current part of the day as the window connects,
    /// so the first frame usually finds it ready. Call at launch.
    public static func prewarm() {
        guard sceneObserver == nil, maxPixelSize == nil else { return }
        sceneObserver = NotificationCenter.default.addObserver(
            forName: UIScene.willConnectNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if let observer = sceneObserver {
                    NotificationCenter.default.removeObserver(observer)
                    sceneObserver = nil
                }
                maxPixelSize = currentScreenPixels()
                Task { _ = await image(for: .current()) }
            }
        }
    }

    static func cachedImage(for phase: CBDayPhase) -> UIImage? {
        guard let cached, cached.phase == phase else { return nil }
        return cached.image
    }

    static func image(for phase: CBDayPhase) async -> UIImage? {
        if let image = cachedImage(for: phase) { return image }
        let task: Task<UIImage?, Never>
        if let loading, loading.phase == phase {
            task = loading.task
        } else {
            let maxPixelSize = maxPixelSize ?? currentScreenPixels()
            task = Task.detached(priority: .userInitiated) { decode(phase, maxPixelSize: maxPixelSize) }
            loading = (phase, task)
        }
        let image = await task.value
        if loading?.phase == phase {
            if let image { cached = (phase, image) }
            loading = nil
        }
        return image
    }

    private static func currentScreenPixels() -> Int? {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return screen.map { Int(max($0.nativeBounds.width, $0.nativeBounds.height)) }
    }

    nonisolated static func decode(_ phase: CBDayPhase, maxPixelSize: Int?) -> UIImage? {
        guard let url = Bundle.module.url(forResource: "landscape-\(phase.rawValue)", withExtension: "heic"),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let maxPixelSize { options[kCGImageSourceThumbnailMaxPixelSize] = maxPixelSize }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// The lavender field: a full-bleed landscape for the current part of the day.
/// The bottom melts into the canvas so content can sit below it.
public struct CBLandscape: View {
    let phase: CBDayPhase
    let fade: Bool
    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(phase: CBDayPhase = .current(), fade: Bool = true) {
        self.phase = phase
        self.fade = fade
        _image = State(initialValue: CBLandscapeImages.cachedImage(for: phase))
    }

    public var body: some View {
        GeometryReader { geo in
            if let image {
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
                    .transition(.opacity)
            } else {
                CBColors.bg
            }
        }
        .task(id: phase) {
            guard let loaded = await CBLandscapeImages.image(for: phase), loaded !== image else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { image = loaded }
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
