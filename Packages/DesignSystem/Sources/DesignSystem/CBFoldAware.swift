import SwiftUI

/// A full-screen layout in two parts that move to either side of the fold
/// when iPhone Duo is partly folded.
///
/// With no active fold (every other iPhone, and iPhone Duo closed or fully
/// open) it shows `flat` as it is, unwrapped. While the fold divides the view
/// it shows `primary` and `secondary` in the system's split arrangement: side
/// by side when the view is wider than tall, otherwise `primary` above
/// `secondary`.
///
/// Build `flat` from the same pieces as the two parts and keep their state in
/// a model or in the enclosing screen, because switching layouts rebuilds them.
public struct CBFoldAware<Flat: View, Primary: View, Secondary: View>: View {
    private let flat: Flat
    private let primary: Primary
    private let secondary: Secondary
    @State private var foldIsActive = false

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
        Group {
            #if DEBUG
            if let simulated = Self.simulatedFold {
                simulatedHalves(simulated)
            } else {
                arranged
            }
            #else
            arranged
            #endif
        }
        .background {
            #if compiler(>=6.4.1)
            if #available(iOS 27.1, *) {
                GeometryReader { proxy in
                    Color.clear.onChange(
                        of: proxy.reservedRegions(kind: .division).contains(where: \.isActive),
                        initial: true
                    ) { _, active in
                        foldIsActive = active
                    }
                }
            }
            #endif
        }
    }

    /// The fold APIs ship in the iOS 27.1 SDK (Swift 6.4.1). Built with an
    /// older Xcode, such as CI's, the flat layout is all there is.
    @ViewBuilder
    private var arranged: some View {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *), foldIsActive {
            ArrangementView {
                primary
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.split)
        } else {
            flat
        }
        #else
        flat
        #endif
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
