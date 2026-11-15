import SwiftUI

/// A full-screen layout in two parts that move to either side of the fold
/// when iPhone Duo is partly folded.
///
/// With no active fold (every other iPhone, and iPhone Duo closed or fully
/// open) it shows `flat`. While the fold divides the view it shows `primary`
/// and `secondary` in the system's split arrangement: side by side when the
/// view is wider than tall, otherwise `primary` above `secondary`.
///
/// Build `flat` from the same pieces as the two parts and keep their state in
/// a model, because switching between the layouts rebuilds the views.
public struct CBFoldAware<Flat: View, Primary: View, Secondary: View>: View {
    private let flat: Flat
    private let primary: Primary
    private let secondary: Secondary

    public init(
        @ViewBuilder flat: () -> Flat,
        @ViewBuilder primary: () -> Primary,
        @ViewBuilder secondary: () -> Secondary
    ) {
        self.flat = flat()
        self.primary = primary()
        self.secondary = secondary()
    }

    public var body: some View {
        GeometryReader { proxy in
            Group {
                #if DEBUG
                if let simulated = Self.simulatedFold {
                    simulatedHalves(simulated)
                } else {
                    arranged(proxy)
                }
                #else
                arranged(proxy)
                #endif
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    @ViewBuilder
    private func arranged(_ proxy: GeometryProxy) -> some View {
        if #available(iOS 27.1, *), proxy.reservedRegions(kind: .division).contains(where: \.isActive) {
            ArrangementView {
                primary
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.split)
        } else {
            flat
        }
    }

    #if DEBUG
    /// CB_DEV_FOLD=book puts the two parts side by side and CB_DEV_FOLD=tabletop
    /// stacks them, with a gap where the fold would be, on a simulator that has
    /// no fold.
    private static var simulatedFold: Axis? {
        switch ProcessInfo.processInfo.environment["CB_DEV_FOLD"] {
        case "book": .horizontal
        case "tabletop": .vertical
        default: nil
        }
    }

    @ViewBuilder
    private func simulatedHalves(_ axis: Axis) -> some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 28))
        layout {
            primary.frame(maxWidth: .infinity, maxHeight: .infinity)
            secondary.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    #endif
}
