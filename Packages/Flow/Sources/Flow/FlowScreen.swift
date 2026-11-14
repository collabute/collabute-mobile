import ActivityKit
import AVFoundation
import DesignSystem
import SwiftUI

/// Flow inside the app, on the field: hold the orb and talk, let go and the
/// cleaned-up text is copied. A quick tap keeps it listening until the next
/// tap. The same controller runs from the Action Button, Control Center and
/// Siri, where it stops by itself when you go quiet.
public struct FlowScreen: View {
    @Bindable var flow: FlowController
    @Environment(\.scenePhase) private var scenePhase

    @State private var pressStartedAt: Date?
    /// The current dictation began with this press (so letting go ends it).
    @State private var pressStartedFlow = false
    /// A quick tap started it: keep listening until the next tap.
    @State private var locked = false
    @State private var copiedId: UUID?
    @ScaledMetric(relativeTo: .title2) private var liveTextSize: CGFloat = 22
    @ScaledMetric(relativeTo: .body) private var statusSize: CGFloat = 15
    @ScaledMetric(relativeTo: .callout) private var rowTextSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var hintSize: CGFloat = 12
    @State private var confirmClear = false
    @State private var micStatus = AVAudioApplication.shared.recordPermission
    @State private var activitiesOn = ActivityAuthorizationInfo().areActivitiesEnabled

    /// Held at least this long, letting go finishes; shorter is a tap.
    private static let holdThreshold: TimeInterval = 0.35

    public init(flow: FlowController) {
        self.flow = flow
    }

    public var body: some View {
        let phase = CBDayPhase.current()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(phase)
                hero
                    .padding(.top, CBSpacing.xl)
                panel
                    .padding(.top, CBSpacing.xl)
                if !flow.history.isEmpty {
                    history
                        .padding(.top, CBSpacing.xxl)
                }
                anywhere
                    .padding(.top, CBSpacing.xxl)
            }
            .padding(.horizontal, CBSpacing.page)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                CBColors.bg
                CBLandscape(phase: phase).frame(height: 460)
            }
            .ignoresSafeArea()
        }
        .task {
            // Ask here, in front: the Action Button starts Flow in the
            // background, where iOS can't ask.
            if AVAudioApplication.shared.recordPermission == .undetermined {
                _ = await AVAudioApplication.requestRecordPermission()
            }
            refreshSetup()
        }
        .onChange(of: scenePhase) { _, now in
            if now == .active { refreshSetup() }
        }
        .onChange(of: flow.phase) { _, now in
            if !now.isActive {
                locked = false
                pressStartedFlow = false
            }
        }
        .confirmationDialog("Clear all recent dictations?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { flow.clearHistory() }
        }
    }

    // MARK: - Header

    private func header(_ phase: CBDayPhase) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Flow")
                .font(CBTypography.largeTitle)
                .tracking(-0.4)
                .foregroundStyle(phase.ink)
            Text("Talk. It's cleaned up and copied, ready to paste anywhere.")
                .font(CBTypography.subhead)
                .foregroundStyle(phase.inkMuted)
        }
        .padding(.top, CBSpacing.l)
    }

    // MARK: - The orb

    private var hero: some View {
        VStack(spacing: CBSpacing.l) {
            orb
                .highPriorityGesture(press)
                .accessibilityElement()
                .accessibilityLabel(flow.phase.isActive ? "Stop Flow" : "Start Flow")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(flow.phase.isActive ? "Stops and copies what you said" : "Starts listening; activate again to stop and copy")
                .accessibilityAction { Task { await flow.toggle() } }

            VStack(spacing: 4) {
                Text(statusLine)
                    .font(.cb(size: statusSize, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .contentTransition(.opacity)
                if flow.phase == .listening {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsed)
                            .font(.cbMono(size: hintSize))
                            .foregroundStyle(CBColors.muted)
                    }
                } else {
                    Text(hint)
                        .font(.cb(size: hintSize))
                        .foregroundStyle(CBColors.muted)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .animation(CBMotion.fast, value: flow.phase)
    }

    private var orb: some View {
        let listening = flow.phase == .listening
        return ZStack {
            FlowOrbRings(flow: flow, listening: listening)
            Circle()
                .fill(listening ? AnyShapeStyle(CBColors.accent) : AnyShapeStyle(LinearGradient(colors: [CBColors.pearl, CBColors.fg], startPoint: .top, endPoint: .bottom)))
                .frame(width: 124, height: 124)
                .shadow(color: CBColors.accent.opacity(listening ? 0.55 : 0.2), radius: listening ? 28 : 14)
                .scaleEffect(pressStartedAt != nil ? 0.94 : 1)
            orbIcon
        }
        .frame(width: 220, height: 220)
        .contentShape(Circle())
    }

    @ViewBuilder
    private var orbIcon: some View {
        switch flow.phase {
        case .starting, .finishing:
            ProgressView().controlSize(.large).tint(CBColors.onAccent)
        case .listening:
            Image(systemName: locked ? "stop.fill" : "waveform")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .symbolEffect(.variableColor.iterative, isActive: !locked)
        case .copied:
            Image(systemName: "checkmark")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(CBColors.bg)
        default:
            Image(systemName: "mic.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(CBColors.bg)
        }
    }

    /// Down starts (or, while listening, marks a stop). Up after a hold
    /// finishes; up after a tap keeps listening until the next tap.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard pressStartedAt == nil else { return }
                pressStartedAt = .now
                if !flow.phase.isActive {
                    pressStartedFlow = true
                    locked = false
                    Task { await flow.start() }
                }
            }
            .onEnded { _ in
                let held = Date.now.timeIntervalSince(pressStartedAt ?? .now)
                pressStartedAt = nil
                if pressStartedFlow {
                    pressStartedFlow = false
                    if held >= Self.holdThreshold {
                        Task { await flow.stop() }
                    } else {
                        locked = true
                    }
                } else if flow.phase == .listening || flow.phase == .starting {
                    Task { await flow.stop() }
                }
            }
    }

    // MARK: - What was said

    @ViewBuilder
    private var panel: some View {
        switch flow.phase {
        case .starting, .listening, .finishing:
            Text(flow.liveText.isEmpty ? "Start talking…" : flow.liveText)
                .font(.cbDisplay(size: liveTextSize, weight: .regular))
                .foregroundStyle(flow.liveText.isEmpty ? CBColors.muted : CBColors.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CBSpacing.l)
                .background(CBColors.card.opacity(0.7), in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
                .animation(CBMotion.fast, value: flow.liveText)
        case .copied(let text):
            resultCard(text)
        case .failed(let message):
            HStack(spacing: CBSpacing.m) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(CBColors.warning)
                Text(message)
                    .font(.cb(size: 14))
                    .foregroundStyle(CBColors.fgSoft)
                Spacer(minLength: 0)
            }
            .padding(CBSpacing.l)
            .background(CBColors.card.opacity(0.7), in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
        case .idle:
            EmptyView()
        }
    }

    private func resultCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text("Copied")
            }
            .font(.cb(size: 12, weight: .semibold))
            .foregroundStyle(CBColors.success)

            Text(text)
                .font(.cbDisplay(size: liveTextSize - 2, weight: .regular))
                .foregroundStyle(CBColors.fg)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: CBSpacing.s) {
                Button {
                    UIPasteboard.general.string = text
                    FlowSounds.copied()
                } label: {
                    Label("Copy again", systemImage: "doc.on.doc")
                }
                ShareLink(item: text) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            .font(.cb(size: 13, weight: .semibold))
            .foregroundStyle(CBColors.fg)
            .buttonStyle(.bordered)
            .tint(CBColors.fg.opacity(0.4))
        }
        .padding(CBSpacing.l)
        .background(CBColors.card.opacity(0.85), in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
    }

    // MARK: - Recent

    private var history: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            HStack {
                sectionLabel("Recent")
                Spacer()
                Button("Clear") { confirmClear = true }
                    .font(.cb(size: hintSize, weight: .medium))
                    .foregroundStyle(CBColors.muted)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Clear recent dictations")
            }
            ForEach(groupedHistory, id: \.title) { group in
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    Text(group.title)
                        .font(.cb(size: 12, weight: .semibold))
                        .foregroundStyle(CBColors.muted)
                    VStack(spacing: 0) {
                        ForEach(group.entries) { entry in
                            historyRow(entry)
                            if entry.id != group.entries.last?.id {
                                Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, CBSpacing.l)
                            }
                        }
                    }
                    .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
                }
            }
            Text("Tap to copy. Touch and hold to share or delete.")
                .font(CBTypography.footnote)
                .foregroundStyle(CBColors.muted)
        }
    }

    private func historyRow(_ entry: FlowEntry) -> some View {
        Button {
            flow.copy(entry)
            FlowSounds.copied()
            withAnimation(CBMotion.fast) { copiedId = entry.id }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copiedId == entry.id { withAnimation(CBMotion.fast) { copiedId = nil } }
            }
        } label: {
            HStack(alignment: .top, spacing: CBSpacing.m) {
                VStack(alignment: .leading, spacing: CBSpacing.xs) {
                    Text(entry.text)
                        .font(.cb(size: rowTextSize))
                        .foregroundStyle(CBColors.fg)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Text(entry.date, format: .dateTime.hour().minute())
                        .font(.cb(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
                Spacer(minLength: CBSpacing.s)
                Image(systemName: copiedId == entry.id ? "checkmark" : "doc.on.doc")
                    .font(.cb(size: 13, weight: .medium))
                    .foregroundStyle(copiedId == entry.id ? CBColors.success : CBColors.muted)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, CBSpacing.m)
            .padding(.horizontal, CBSpacing.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(copiedId == entry.id ? "Copied" : "Copies this dictation")
        .contextMenu {
            Button { flow.copy(entry) } label: { Label("Copy", systemImage: "doc.on.doc") }
            ShareLink(item: entry.text) { Label("Share", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { withAnimation { flow.delete(entry) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private struct DayGroup {
        let title: String
        let entries: [FlowEntry]
    }

    private var groupedHistory: [DayGroup] {
        let calendar = Calendar.current
        var groups: [DayGroup] = []
        for entry in flow.history {
            let title: String
            if calendar.isDateInToday(entry.date) {
                title = "Today"
            } else if calendar.isDateInYesterday(entry.date) {
                title = "Yesterday"
            } else {
                title = entry.date.formatted(.dateTime.weekday(.wide).month().day())
            }
            if let last = groups.last, last.title == title {
                groups[groups.count - 1] = DayGroup(title: title, entries: last.entries + [entry])
            } else {
                groups.append(DayGroup(title: title, entries: [entry]))
            }
        }
        return groups
    }

    // MARK: - Anywhere

    private var anywhere: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("Use Flow anywhere")
            VStack(spacing: 0) {
                actionButtonSetup
                divider
                setupRow("switch.2", "Control Center and Lock Screen", "Add the Flow control")
                divider
                setupRow("mic", "Siri", "\u{201C}Start Flow in Collabute\u{201D}")
                divider
                checkRow(
                    "Microphone",
                    ok: micStatus == .granted,
                    okText: "Allowed",
                    fixText: micStatus == .undetermined ? "Allow" : "Turn on"
                ) {
                    if micStatus == .undetermined {
                        Task {
                            _ = await AVAudioApplication.requestRecordPermission()
                            refreshSetup()
                        }
                    } else {
                        openSettings()
                    }
                }
                divider
                checkRow("Live Activities", ok: activitiesOn, okText: "On", fixText: "Turn on") { openSettings() }
            }
            .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            Text("Press once and talk. From the button, Flow stops by itself when you go quiet; press again to stop sooner. You'll hear a tone at the start and end.")
                .font(CBTypography.footnote)
                .foregroundStyle(CBColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// iOS won't let an app in the background write the clipboard, but
    /// Shortcuts may: a two-step shortcut on the Action Button copies.
    private var actionButtonSetup: some View {
        HStack(alignment: .top, spacing: CBSpacing.m) {
            Image(systemName: "button.vertical.left.press")
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(CBColors.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 6) {
                Text("Action Button").font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg)
                Text("Add the \u{201C}Flow to Clipboard\u{201D} shortcut (Share › Shortcuts), then pick it in Settings › Action Button › Shortcut. Hold the button, talk, and stop talking: it's copied.")
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let file = Bundle.main.url(forResource: "Flow to Clipboard", withExtension: "shortcut") {
                    // The two-step shortcut, ready made: share it to Shortcuts.
                    ShareLink(item: file) {
                        Label("Add the shortcut", systemImage: "plus")
                    }
                    .font(.cb(size: 13, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(CBColors.accent)
                    .foregroundStyle(CBColors.onAccent)
                } else {
                    Button("Open Shortcuts") {
                        if let url = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(url) }
                    }
                    .font(.cb(size: 13, weight: .semibold))
                    .buttonStyle(.bordered)
                    .tint(CBColors.accent)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, CBSpacing.l)
        .padding(.vertical, CBSpacing.m)
    }

    private var divider: some View {
        Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, 52)
    }

    private func setupRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: CBSpacing.m) {
            Image(systemName: symbol)
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(CBColors.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg)
                Text(detail).font(.cb(size: 12)).foregroundStyle(CBColors.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, CBSpacing.l)
        .padding(.vertical, CBSpacing.m)
    }

    private func checkRow(_ title: String, ok: Bool, okText: String, fixText: String, fix: @escaping () -> Void) -> some View {
        HStack(spacing: CBSpacing.m) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(ok ? CBColors.success : CBColors.warning)
                .frame(width: 24)
            Text(title).font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg)
            Spacer(minLength: 0)
            if ok {
                Text(okText).font(.cb(size: 12, weight: .medium)).foregroundStyle(CBColors.muted)
            } else {
                Button(fixText, action: fix)
                    .font(.cb(size: 13, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(CBColors.accent)
                    .foregroundStyle(CBColors.onAccent)
            }
        }
        .padding(.horizontal, CBSpacing.l)
        .padding(.vertical, CBSpacing.m)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
    }

    private func refreshSetup() {
        micStatus = AVAudioApplication.shared.recordPermission
        activitiesOn = ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Words

    private var statusLine: String {
        switch flow.phase {
        case .idle: return "Hold to talk"
        case .starting: return "Starting…"
        case .listening: return locked ? "Listening · tap to finish" : (pressStartedFlow ? "Let go to finish" : "Listening · tap to finish")
        case .finishing: return "Cleaning up…"
        case .copied: return "Copied. Paste it anywhere."
        case .failed: return "That didn't work"
        }
    }

    private var hint: String {
        switch flow.phase {
        case .idle, .copied, .failed: return "or tap once and talk, then tap again"
        default: return " "
        }
    }

    private var statusColor: Color {
        switch flow.phase {
        case .failed: return CBColors.warning
        case .copied: return CBColors.success
        default: return CBColors.fg
        }
    }

    private var elapsed: String {
        guard let started = flow.startedAtForDisplay else { return "" }
        let seconds = max(0, Int(Date.now.timeIntervalSince(started)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// The two soft rings that breathe with the voice. Only this view redraws
/// with the level, at most 30 times a second and only while listening; with
/// Reduce Motion the rings stay still.
private struct FlowOrbRings: View {
    let flow: FlowController
    let listening: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothed = Smoothed()

    private final class Smoothed {
        var value: CGFloat = 0
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !listening || reduceMotion)) { _ in
            let level = currentLevel()
            ZStack {
                Circle()
                    .fill(CBColors.accent.opacity(listening ? 0.16 : 0.06))
                    .frame(width: 210, height: 210)
                    .scaleEffect(listening ? 0.9 + level * 0.35 : 0.86)
                Circle()
                    .fill(CBColors.accent.opacity(listening ? 0.26 : 0.1))
                    .frame(width: 168, height: 168)
                    .scaleEffect(listening ? 0.92 + level * 0.22 : 0.9)
            }
        }
        .accessibilityHidden(true)
    }

    private func currentLevel() -> CGFloat {
        guard listening, !reduceMotion else {
            smoothed.value = 0
            return 0
        }
        let target = CGFloat(min(flow.level * 1.6, 1))
        smoothed.value += (target - smoothed.value) * 0.35
        return smoothed.value
    }
}
