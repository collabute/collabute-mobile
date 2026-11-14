import ActivityKit
import AppIntents
import FlowShared
import SwiftUI
import WidgetKit

@main
struct CollabuteWidgets: WidgetBundle {
    var body: some Widget {
        FlowControl()
        ObveeControl()
        FlowLiveActivity()
    }
}

// Brand colours (the extension doesn't link the app's design system).
private enum Brand {
    static let canvas = Color(red: 13 / 255, green: 13 / 255, blue: 13 / 255)
    static let pearl = Color(red: 239 / 255, green: 232 / 255, blue: 242 / 255)
    static let muted = Color(red: 163 / 255, green: 158 / 255, blue: 166 / 255)
    static let lavender = Color(red: 180 / 255, green: 165 / 255, blue: 245 / 255)
    static let mint = Color(red: 134 / 255, green: 214 / 255, blue: 168 / 255)
    static let coral = Color(red: 240 / 255, green: 120 / 255, blue: 114 / 255)
}

// MARK: - Control Center, Lock Screen and Action Button

struct FlowControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.collabute.mobile.flow") {
            ControlWidgetButton(action: ToggleFlowIntent()) {
                Label("Flow", systemImage: "waveform")
            }
        }
        .displayName("Flow")
        .description("Talk, and the cleaned-up text is copied for you to paste.")
    }
}

struct ObveeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.collabute.mobile.obvee") {
            ControlWidgetButton(action: TalkToObveeIntent()) {
                Label("Obvee", systemImage: "bubble.left.and.text.bubble.right")
            }
        }
        .displayName("Talk to Obvee")
        .description("Start a voice conversation with Obvee.")
    }
}

// MARK: - Live Activity

struct FlowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlowActivityAttributes.self) { context in
            FlowLockScreenView(state: shown(context), obvee: context.attributes.isObvee)
                .activityBackgroundTint(Brand.canvas)
                .activitySystemActionForegroundColor(Brand.pearl)
        } dynamicIsland: { context in
            let state = shown(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        IslandMark(state: state, obvee: context.attributes.isObvee, size: 18)
                        Text(context.attributes.isObvee ? "Obvee" : "Flow")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Brand.pearl)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CompactTrailing(state: state, obvee: context.attributes.isObvee)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        SpokenText(text: flowCaption(state, obvee: context.attributes.isObvee), size: 15, color: state.text.isEmpty ? Brand.muted : Brand.pearl, lines: 2)
                        if context.attributes.isObvee, state.phase != .failed {
                            Button(intent: EndObveeIntent()) {
                                Label("End", systemImage: "xmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(Brand.lavender)
                        } else if state.needsCopy == true {
                            Button(intent: CopyFlowIntent()) {
                                Label("Copy", systemImage: "doc.on.doc")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(Brand.mint)
                        } else if state.phase == .listening {
                            Button(intent: StopFlowIntent()) {
                                Label("Stop and copy", systemImage: "stop.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(Brand.lavender)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                IslandMark(state: state, obvee: context.attributes.isObvee, size: 14)
            } compactTrailing: {
                CompactTrailing(state: state, obvee: context.attributes.isObvee)
            } minimal: {
                // Shared with another activity, the island is tiny and iOS
                // animates each update late: a still mark reads better than
                // bars that lag the voice.
                if state.phase == .listening {
                    Image(systemName: "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.lavender)
                } else {
                    IslandMark(state: state, obvee: context.attributes.isObvee, size: 12)
                }
            }
            .keylineTint(Brand.lavender)
        }
    }
}

/// What the island shows. A listening or finishing island the app stopped
/// refreshing (the app was killed) is stale: say Flow stopped instead of
/// pretending to listen.
private func shown(_ context: ActivityViewContext<FlowActivityAttributes>) -> FlowActivityAttributes.ContentState {
    guard context.isStale, context.state.phase == .listening || context.state.phase == .finishing else { return context.state }
    return FlowActivityAttributes.ContentState(phase: .failed, text: "Flow stopped. Open Collabute to try again.", startedAt: context.state.startedAt)
}

/// Left side of the island: bars that move with the voice while listening,
/// then what happened.
private struct IslandMark: View {
    let state: FlowActivityAttributes.ContentState
    let obvee: Bool
    let size: CGFloat

    var body: some View {
        mark
            .accessibilityElement()
            .accessibilityLabel(flowTitle(state.phase, obvee: obvee))
    }

    @ViewBuilder
    private var mark: some View {
        switch state.phase {
        case .listening:
            LevelBars(levels: state.levels ?? [], height: size + 4)
        case .finishing:
            Image(systemName: "sparkles")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Brand.lavender)
        case .copied:
            Image(systemName: obvee ? "waveform" : "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Brand.mint)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Brand.coral)
        }
    }
}

/// Five bars shaped by the current voice level. They don't scroll through
/// past levels (each update would then slide, and iOS plays updates late, so
/// the bars trailed the voice); they just stand taller or shorter, with no
/// animation of their own.
private struct LevelBars: View {
    let levels: [Double]
    let height: CGFloat

    private static let shape: [Double] = [0.55, 0.85, 1, 0.8, 0.5]

    var body: some View {
        let level = levels.last ?? 0
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(Self.shape.enumerated()), id: \.offset) { _, weight in
                Capsule()
                    .fill(Brand.lavender)
                    .frame(width: 3, height: max(4, height * (0.25 + 0.75 * level * weight)))
            }
        }
        .frame(height: height)
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

/// What was said, right-to-left when it's Persian, Arabic or Hebrew.
private struct SpokenText: View {
    let text: String
    let font: Font
    let color: Color
    let lines: Int

    init(text: String, size: CGFloat, color: Color, lines: Int) {
        self.init(text: text, font: .system(size: size), color: color, lines: lines)
    }

    init(text: String, style: Font.TextStyle, color: Color, lines: Int) {
        self.init(text: text, font: .system(style), color: color, lines: lines)
    }

    private init(text: String, font: Font, color: Color, lines: Int) {
        self.text = text
        self.font = font
        self.color = color
        self.lines = lines
    }

    var body: some View {
        let rtl = isRightToLeft(text)
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(lines)
            .multilineTextAlignment(rtl ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

private func isRightToLeft(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: return false
        default: continue
        }
    }
    return false
}

/// Right side of the compact island: the running time while listening, then
/// what happened. A timer Text sizes itself for hours, so it gets a fixed width.
private struct CompactTrailing: View {
    let state: FlowActivityAttributes.ContentState
    let obvee: Bool

    var body: some View {
        switch state.phase {
        case .listening:
            Text(timerInterval: state.startedAt...state.startedAt.addingTimeInterval(3_600), countsDown: false, showsHours: false)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Brand.lavender)
                .frame(width: 40, alignment: .trailing)
        case .copied where !obvee:
            Text(state.needsCopy == true ? "Ready" : "Copied")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.mint)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Brand.muted)
        case .finishing:
            Text("Cleaning")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.muted)
        default:
            EmptyView()
        }
    }
}

private struct FlowLockScreenView: View {
    let state: FlowActivityAttributes.ContentState
    let obvee: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IslandMark(state: state, obvee: obvee, size: 20)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(state.needsCopy == true ? "Ready to copy" : flowTitle(state.phase, obvee: obvee))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.pearl)
                    if state.phase == .listening {
                        Text(state.startedAt, style: .timer)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Brand.muted)
                    }
                }
                SpokenText(text: flowCaption(state, obvee: obvee), style: .footnote, color: Brand.muted, lines: 2)
            }
            Spacer(minLength: 0)
            if obvee, state.phase != .failed {
                Button(intent: EndObveeIntent()) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.canvas)
                        .frame(width: 44, height: 44)
                        .background(Brand.lavender, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End conversation")
            } else if !obvee, state.needsCopy == true {
                Button(intent: CopyFlowIntent()) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.canvas)
                        .frame(width: 44, height: 44)
                        .background(Brand.mint, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy")
            } else if !obvee, state.phase == .listening {
                Button(intent: StopFlowIntent()) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.canvas)
                        .frame(width: 44, height: 44)
                        .background(Brand.lavender, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop and copy")
            }
        }
        .padding(16)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private func flowTitle(_ phase: FlowActivityAttributes.ContentState.Phase, obvee: Bool = false) -> String {
    if obvee {
        switch phase {
        case .listening: return "Obvee is listening"
        case .finishing: return "Obvee is on it"
        case .copied: return "Obvee"
        case .failed: return "Conversation ended"
        }
    }
    switch phase {
    case .listening: return "Flow is listening"
    case .finishing: return "Cleaning up"
    case .copied: return "Copied"
    case .failed: return "Flow stopped"
    }
}

private func flowCaption(_ state: FlowActivityAttributes.ContentState, obvee: Bool = false) -> String {
    if !state.text.isEmpty { return state.text }
    if obvee {
        switch state.phase {
        case .listening: return "Go ahead, I'm listening."
        case .finishing: return "Working on it…"
        case .copied: return ""
        case .failed: return "Talk to Obvee anytime."
        }
    }
    switch state.phase {
    case .listening: return "Talk. It stops when you go quiet."
    case .finishing: return "One moment…"
    case .copied: return "Copied. Paste it anywhere."
    case .failed: return "Try again."
    }
}
