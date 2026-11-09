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
            FlowLockScreenView(state: context.state, obvee: context.attributes.isObvee)
                .activityBackgroundTint(Brand.canvas)
                .activitySystemActionForegroundColor(Brand.pearl)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.isObvee ? "Obvee" : "Flow", systemImage: flowIcon(context.state.phase, obvee: context.attributes.isObvee))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(flowTint(context.state.phase))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.phase == .listening {
                        Text(context.state.startedAt, style: .timer)
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundStyle(Brand.muted)
                            .frame(maxWidth: 64, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(flowCaption(context.state, obvee: context.attributes.isObvee))
                            .font(.system(size: 14))
                            .foregroundStyle(Brand.pearl)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if context.attributes.isObvee, context.state.phase != .failed {
                            Button(intent: EndObveeIntent()) {
                                Label("End", systemImage: "xmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(Brand.lavender)
                        } else if context.state.phase == .listening {
                            Button(intent: StopFlowIntent()) {
                                Label("Stop and copy", systemImage: "stop.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(Brand.lavender)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: flowIcon(context.state.phase, obvee: context.attributes.isObvee))
                    .foregroundStyle(flowTint(context.state.phase))
            } compactTrailing: {
                CompactTrailing(state: context.state, obvee: context.attributes.isObvee)
            } minimal: {
                Image(systemName: flowIcon(context.state.phase, obvee: context.attributes.isObvee))
                    .foregroundStyle(flowTint(context.state.phase))
            }
            .keylineTint(Brand.lavender)
        }
    }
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
            Text("Copied")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.mint)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Brand.muted)
        default:
            Image(systemName: "ellipsis")
                .foregroundStyle(Brand.muted)
        }
    }
}

private struct FlowLockScreenView: View {
    let state: FlowActivityAttributes.ContentState
    let obvee: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: flowIcon(state.phase, obvee: obvee))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(flowTint(state.phase))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(flowTitle(state.phase, obvee: obvee))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.pearl)
                    if state.phase == .listening {
                        Text(state.startedAt, style: .timer)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Brand.muted)
                    }
                }
                Text(flowCaption(state, obvee: obvee))
                    .font(.system(size: 13))
                    .foregroundStyle(Brand.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if obvee, state.phase != .failed {
                Button(intent: EndObveeIntent()) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.canvas)
                        .frame(width: 40, height: 40)
                        .background(Brand.lavender, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End conversation")
            } else if !obvee, state.phase == .listening {
                Button(intent: StopFlowIntent()) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.canvas)
                        .frame(width: 40, height: 40)
                        .background(Brand.lavender, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop and copy")
            }
        }
        .padding(16)
    }
}

private func flowIcon(_ phase: FlowActivityAttributes.ContentState.Phase, obvee: Bool = false) -> String {
    switch phase {
    case .listening: return obvee ? "ear" : "waveform"
    case .finishing: return "ellipsis"
    case .copied: return obvee ? "waveform" : "doc.on.clipboard"
    case .failed: return obvee ? "checkmark" : "exclamationmark.triangle"
    }
}

private func flowTint(_ phase: FlowActivityAttributes.ContentState.Phase) -> Color {
    switch phase {
    case .copied: return Brand.mint
    case .failed: return Brand.coral
    default: return Brand.lavender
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
    case .listening: return "Press the Action Button again to stop."
    case .finishing: return "One moment…"
    case .copied: return "Paste it anywhere."
    case .failed: return "Try again."
    }
}
