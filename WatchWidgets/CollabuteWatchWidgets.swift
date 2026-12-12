import SwiftUI
import WidgetKit

// MARK: - Shared Timeline Entry

struct WatchLaunchEntry: TimelineEntry {
    let date: Date
}

struct WatchLaunchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchLaunchEntry {
        WatchLaunchEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchLaunchEntry) -> Void) {
        completion(WatchLaunchEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchLaunchEntry>) -> Void) {
        completion(Timeline(entries: [WatchLaunchEntry(date: .now)], policy: .never))
    }
}

// MARK: - Flow Complication (1-tap voice → clipboard)

struct WatchFlowWidget: Widget {
    let kind = "CollabuteWatchFlowWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchLaunchProvider()) { _ in
            WatchFlowComplicationView()
                .widgetURL(URL(string: "collabute-watch://flow/start"))
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Collabute Flow")
        .description("Tap to dictate and copy cleaned text to your clipboard.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

private struct WatchFlowComplicationView: View {
    @Environment(\.widgetFamily) private var family
    private let accent = Color(red: 0.706, green: 0.647, blue: 0.961)

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
            }
        case .accessoryCorner:
            Image(systemName: "mic.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .widgetLabel {
                    Text("Flow")
                }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Collabute Flow")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text("Tap to dictate")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        case .accessoryInline:
            Label("Collabute Flow", systemImage: "mic.fill")
        default:
            Image(systemName: "mic.fill")
        }
    }
}

// MARK: - Meeting Recording Complication (1-tap record meeting)

struct WatchRecordWidget: Widget {
    let kind = "CollabuteWatchRecordWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchLaunchProvider()) { _ in
            WatchRecordComplicationView()
                .widgetURL(URL(string: "collabute-watch://meeting/start"))
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Record Meeting")
        .description("Start recording a Collabute meeting with live notes.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryRectangular,
        ])
    }
}

private struct WatchRecordComplicationView: View {
    @Environment(\.widgetFamily) private var family
    private let recordRed = Color(red: 0.937, green: 0.267, blue: 0.267)

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(recordRed)
            }
        case .accessoryCorner:
            Image(systemName: "record.circle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(recordRed)
                .widgetLabel {
                    Text("Record")
                }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(recordRed)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Record Meeting")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text("Live notes & summary")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        default:
            Image(systemName: "record.circle.fill")
        }
    }
}

@main
struct CollabuteWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WatchFlowWidget()
        WatchRecordWidget()
    }
}
