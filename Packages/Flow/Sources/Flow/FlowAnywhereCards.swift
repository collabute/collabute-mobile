import DesignSystem
import SwiftUI

/// The ways to use Flow and Obvee without opening the app, one swipeable
/// card each: where it lives on the phone, the steps, and its one button.
struct FlowAnywhereCards: View {
    @State private var current: Way? = .actionButton
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 14
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .caption) private var smallSize: CGFloat = 12

    enum Way: CaseIterable, Identifiable {
        case actionButton, controlCenter, obvee
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: CBSpacing.m) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: CBSpacing.m) {
                    ForEach(Way.allCases) { way in
                        card(way)
                            .containerRelativeFrame(.horizontal) { length, _ in length - CBSpacing.page * 2 - 24 }
                            .frame(maxHeight: .infinity, alignment: .top)
                            .id(way)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .contentMargins(.horizontal, CBSpacing.page, for: .scrollContent)
            .padding(.horizontal, -CBSpacing.page)

            HStack(spacing: 6) {
                ForEach(Way.allCases) { way in
                    Circle()
                        .fill(way == current ? CBColors.fg : CBColors.fg.opacity(0.2))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: - Cards

    @ViewBuilder
    private func card(_ way: Way) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            illustration(way)
            VStack(alignment: .leading, spacing: CBSpacing.xs) {
                Text(title(way))
                    .font(.cb(size: titleSize, weight: .bold))
                    .foregroundStyle(CBColors.fg)
                Text(.init(lead(way)))
                    .font(.cb(size: bodySize))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, CBSpacing.xs)
            steps(way)
                .padding(.horizontal, CBSpacing.xs)
            Spacer(minLength: 0)
            switch way {
            case .actionButton:
                addShortcutButton("Flow to Clipboard")
                    .padding(.horizontal, CBSpacing.xs)
            case .obvee:
                addShortcutButton("Talk to Obvee")
                    .padding(.horizontal, CBSpacing.xs)
            case .controlCenter:
                EmptyView()
            }
            Text(.init(footnote(way)))
                .font(.cb(size: smallSize))
                .foregroundStyle(CBColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CBSpacing.xs)
        }
        .padding(CBSpacing.m)
        .padding(.bottom, CBSpacing.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.xl, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func title(_ way: Way) -> String {
        switch way {
        case .actionButton: return "Action Button"
        case .controlCenter: return "Control Center"
        case .obvee: return "Hey Obvee"
        }
    }

    private func lead(_ way: Way) -> String {
        switch way {
        case .actionButton:
            return "The fastest way. Press the button on the side of your iPhone, talk, and pause. Your words are copied, ready to paste in any app."
        case .controlCenter:
            return "A Flow button one swipe away, in any app. Tap it, talk, and your words are copied."
        case .obvee:
            return "Say **\u{201C}Hey Obvee\u{201D}** from anywhere and Obvee starts listening. Your iPhone lets you set up your own phrase in Settings."
        }
    }

    private func stepTexts(_ way: Way) -> [String] {
        switch way {
        case .actionButton:
            return [
                "Tap **Add the shortcut** below, then **Add Shortcut**.",
                "In **Settings \u{203A} Action Button**, swipe to **Shortcut** and choose **Flow to Clipboard**.",
                "Press the button, talk, and pause. Then paste.",
            ]
        case .controlCenter:
            return [
                "Swipe down from the top-right corner of the screen.",
                "Touch and hold an empty spot, then tap **Add a Control**.",
                "Search **Collabute** and tap **Flow**.",
            ]
        case .obvee:
            return [
                "Tap **Add the shortcut** below, then **Add Shortcut**.",
                "Open **Settings \u{203A} Accessibility \u{203A} Vocal Shortcuts**, tap **Add Action**, and choose **Talk to Obvee**.",
                "Type **Hey Obvee** as the phrase, then say it three times.",
            ]
        }
    }

    private func footnote(_ way: Way) -> String {
        switch way {
        case .actionButton:
            return "On iPhone 15 Pro and later. Flow stops by itself when you go quiet; press again to stop sooner."
        case .controlCenter:
            return "On the Lock Screen too: touch and hold it, tap **Customize**, and swap Flow in for the flashlight or camera."
        case .obvee:
            return "Your iPhone listens for the phrase on the device itself and shows a small icon at the top while it does."
        }
    }

    private func steps(_ way: Way) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            ForEach(Array(stepTexts(way).enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: CBSpacing.m) {
                    Text("\(index + 1)")
                        .font(.cb(size: 12, weight: .bold))
                        .foregroundStyle(CBColors.accent)
                        .frame(width: 22, height: 22)
                        .background(CBColors.accentSoft, in: Circle())
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                        .accessibilityHidden(true)
                    Text(.init(text))
                        .font(.cb(size: bodySize))
                        .foregroundStyle(CBColors.fg)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text("Step \(index + 1): ") + Text(.init(text)))
                }
            }
        }
    }

    /// Signed shortcuts shipped in the app. Flow to Clipboard exists because
    /// iOS won't let an app in the background write the clipboard, but
    /// Shortcuts may. Talk to Obvee exists because Vocal Shortcuts only lists
    /// shortcuts in the person's library.
    @ViewBuilder
    private func addShortcutButton(_ name: String) -> some View {
        if let file = Bundle.main.url(forResource: name, withExtension: "shortcut") {
            ShareLink(item: file) {
                Label("Add the shortcut", systemImage: "plus")
                    .font(.cb(size: 14, weight: .semibold))
                    .padding(.horizontal, 4)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(CBColors.accent)
            .foregroundStyle(CBColors.onAccent)
        } else {
            Button {
                if let url = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(url) }
            } label: {
                Text("Open Shortcuts")
                    .font(.cb(size: 14, weight: .semibold))
                    .frame(minHeight: 32)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(CBColors.accent)
        }
    }

    // MARK: - Pictures

    private func illustration(_ way: Way) -> some View {
        ZStack {
            switch way {
            case .actionButton: actionButtonPicture
            case .controlCenter: controlCenterPicture
            case .obvee: obveePicture
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 130)
        .background(CBColors.bg, in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
        .accessibilityHidden(true)
    }

    private var actionButtonPicture: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .trailing, spacing: 8) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(CBColors.accent)
                Text("Action Button")
                    .font(.cb(size: 11))
                    .foregroundStyle(CBColors.muted)
            }
            .padding(.top, 30)
            .padding(.trailing, 20)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(CBColors.hairStrong, lineWidth: 2.5)
                    .frame(width: 92, height: 170)
                Capsule().fill(CBColors.secondary).frame(width: 28, height: 8).offset(x: 32, y: 10)
                Circle().fill(CBColors.accentSoft).frame(width: 30, height: 30).offset(x: -15, y: 26)
                Capsule().fill(CBColors.accent).frame(width: 5, height: 24).offset(x: -2.5, y: 29)
                HStack(spacing: 4) {
                    Image(systemName: "waveform").font(.system(size: 11, weight: .semibold)).foregroundStyle(CBColors.accent)
                    Text("0:04").font(.cb(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(CBColors.fg)
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(CBColors.secondary, in: Capsule())
                .offset(x: 16, y: 60)
            }
            .frame(width: 92, height: 130, alignment: .top)
            .padding(.top, 14)
        }
        .frame(height: 130, alignment: .top)
    }

    private var controlCenterPicture: some View {
        VStack(spacing: 8) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<2) { row in
                    GridRow {
                        ForEach(0..<4) { column in
                            let flow = row == 1 && column == 1
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(flow ? CBColors.accent : CBColors.secondary)
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if flow {
                                        Image(systemName: "waveform")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(CBColors.onAccent)
                                    }
                                }
                        }
                    }
                }
            }
            Text("Flow")
                .font(.cb(size: 11, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .offset(x: -21)
        }
    }

    private var obveePicture: some View {
        VStack(spacing: 6) {
            Text("\u{201C}Hey Obvee\u{201D}")
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(CBColors.secondary, in: Capsule())
            Circle()
                .fill(RadialGradient(colors: [CBTones.rose, CBTones.lavender, CBTones.sky], center: UnitPoint(x: 0.35, y: 0.35), startRadius: 2, endRadius: 34))
                .frame(width: 50, height: 50)
                .padding(6)
                .overlay(Circle().strokeBorder(CBColors.accent.opacity(0.25), lineWidth: 2))
        }
    }
}
