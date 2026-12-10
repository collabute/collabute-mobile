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

    /// Redrawn every minute: a meeting that ended leaves, "in 5m" counts down
    /// and "Now" shows when it starts.
    public var body: some View {
        if !store.upcoming.isEmpty {
            TimelineView(.everyMinute) { context in
                card(now: context.date)
            }
        }
    }

    @ViewBuilder
    private func card(now: Date) -> some View {
        let events = Array(store.upcoming(at: now).prefix(3))
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: CBSpacing.s) {
                Text("TODAY")
                    .font(CBTypography.caption)
                    .tracking(0.6)
                    .foregroundStyle(CBColors.mutedStrong)
                    .accessibilityLabel("Today")
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(events) { event in
                        row(event, now: now)
                        if event.id != events.last?.id {
                            Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, CBSpacing.l)
                        }
                    }
                }
                .glassEffect(.regular, in: .rect(cornerRadius: CBRadius.m))
            }
        }
    }

    private func row(_ event: CalendarEvent, now: Date) -> some View {
        HStack(spacing: CBSpacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(event))
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if event.isHappening(at: now) {
                        Circle().fill(CBColors.record).frame(width: 6, height: 6)
                        Text("Now").foregroundStyle(CBColors.record)
                    } else {
                        Text(event.startTime.formatted(date: .omitted, time: .shortened)).foregroundStyle(CBColors.mutedStrong)
                        if let until = Self.until(event.startTime, now: now) {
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
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary(event, now: now))
            Spacer(minLength: CBSpacing.s)
            if let url = event.joinURL {
                Button { openURL(url) } label: {
                    Text("Join")
                        .font(.cb(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, CBSpacing.m)
                        .padding(.vertical, 6)
                        .background(CBColors.secondary, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Join \(title(event))")
            }
            Button { onRecord(event) } label: {
                Image(systemName: "record.circle")
                    .font(.cb(size: 18, weight: .semibold))
                    .foregroundStyle(CBColors.record)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Record \(title(event))")
        }
        .padding(.leading, CBSpacing.l)
        .padding(.trailing, CBSpacing.xs)
        .padding(.vertical, CBSpacing.xs)
        .contextMenu {
            Button { Task { await store.dismiss(event) } } label: {
                Label("Hide from Today", systemImage: "eye.slash")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Hide from Today") { Task { await store.dismiss(event) } }
    }

    private func title(_ event: CalendarEvent) -> String {
        event.title.isEmpty ? "Untitled meeting" : event.title
    }

    private func summary(_ event: CalendarEvent, now: Date) -> String {
        var parts = [title(event)]
        if event.isHappening(at: now) {
            parts.append("happening now")
        } else {
            parts.append("at \(event.startTime.formatted(date: .omitted, time: .shortened))")
            if let until = Self.until(event.startTime, now: now) { parts.append(until) }
        }
        if !event.attendees.isEmpty { parts.append("\(event.attendees.count) people") }
        if event.prep != nil { parts.append("prep ready") }
        return parts.joined(separator: ", ")
    }

    static func until(_ date: Date, now: Date) -> String? {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        guard minutes > 0 else { return nil }
        if minutes < 60 { return "in \(minutes)m" }
        if minutes < 24 * 60 { return "in \(minutes / 60)h" }
        return nil
    }
}
