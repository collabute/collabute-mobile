import DesignSystem
import SwiftUI

/// Home's "Today": the next meetings from your calendar (like desktop Home's
/// timeline), each with Join and Record.
public struct TodayMeetingsView: View {
    @Bindable var store: UpcomingStore
    let onRecord: (CalendarEvent) -> Void
    @Environment(\.openURL) private var openURL

    public init(store: UpcomingStore, onRecord: @escaping (CalendarEvent) -> Void) {
        self.store = store
        self.onRecord = onRecord
    }

    public var body: some View {
        let events = Array(store.upcoming.prefix(3))
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: CBSpacing.s) {
                Text("TODAY")
                    .font(CBTypography.caption)
                    .tracking(0.6)
                    .foregroundStyle(CBColors.mutedStrong)
                VStack(spacing: 0) {
                    ForEach(events) { event in
                        row(event)
                        if event.id != events.last?.id {
                            Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, CBSpacing.l)
                        }
                    }
                }
                .glassEffect(.regular, in: .rect(cornerRadius: CBRadius.m))
            }
        }
    }

    private func row(_ event: CalendarEvent) -> some View {
        HStack(spacing: CBSpacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title.isEmpty ? "Untitled meeting" : event.title)
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if event.isHappeningNow {
                        Circle().fill(CBColors.record).frame(width: 6, height: 6)
                        Text("Now").foregroundStyle(CBColors.record)
                    } else {
                        Text(event.startTime.formatted(date: .omitted, time: .shortened)).foregroundStyle(CBColors.mutedStrong)
                        if let until = Self.until(event.startTime) {
                            Text("· \(until)").foregroundStyle(CBColors.accent)
                        }
                    }
                    if !event.attendees.isEmpty {
                        Text("· \(event.attendees.count) people").foregroundStyle(CBColors.muted)
                    }
                    if event.prep != nil {
                        Text("· Prep ready").foregroundStyle(CBColors.accent)
                    }
                }
                .font(.cbMono(size: 11))
            }
            Spacer(minLength: CBSpacing.s)
            if let url = event.joinURL {
                Button { openURL(url) } label: {
                    Text("Join")
                        .font(.cb(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, CBSpacing.m)
                        .padding(.vertical, 6)
                        .background(CBColors.secondary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button { onRecord(event) } label: {
                Image(systemName: "record.circle")
                    .font(.cb(size: 18, weight: .semibold))
                    .foregroundStyle(CBColors.record)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Record \(event.title)")
        }
        .padding(.horizontal, CBSpacing.l)
        .padding(.vertical, CBSpacing.m)
        .contextMenu {
            Button(role: .destructive) { Task { await store.dismiss(event) } } label: {
                Label("Hide from Today", systemImage: "eye.slash")
            }
        }
    }

    static func until(_ date: Date) -> String? {
        let minutes = Int(date.timeIntervalSinceNow / 60)
        guard minutes > 0 else { return nil }
        if minutes < 60 { return "in \(minutes)m" }
        if minutes < 24 * 60 { return "in \(minutes / 60)h" }
        return nil
    }
}
