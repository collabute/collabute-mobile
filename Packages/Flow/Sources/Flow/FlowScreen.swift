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
        CBFoldAware {
            page(landscape: phase) {
                header(phase)
                hero
                    .padding(.top, CBSpacing.s)
                panel
                    .padding(.top, CBSpacing.xl)
                historySection
                anywhere
                    .padding(.top, CBSpacing.xxl)
            }
        } primary: {
            page(landscape: phase) {
                header(phase)
                hero
                    .padding(.top, CBSpacing.s)
                panel
                    .padding(.top, CBSpacing.xl)
            }
        } secondary: {
            page {
                historySection
                anywhere
                    .padding(.top, CBSpacing.xxl)
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
        .task {
            // No prompt here: every tab is built at launch, so this runs even
            // when Flow isn't showing. The setup row's Allow and the first
            // press of the orb ask in context.
            refreshSetup()
        }
        .onChange(of: scenePhase) { _, now in
            if now == .active { refreshSetup() }
        }
        .onChange(of: flow.phase) { _, now in
            // The orb may just have asked for the microphone.
            if micStatus == .undetermined { refreshSetup() }
            if !now.isActive {
                locked = false
                pressStartedFlow = false
            }
        }
        .confirmationDialog("Clear all recent dictations?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { flow.clearHistory() }
        }
    }

    /// One scrolling column, capped in width on a wide display.
    private func page<Content: View>(
        landscape: CBDayPhase? = nil,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        let column = content()
        return GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    column
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.bottom, CBSpacing.xl)
                .cbReadableWidth()
                .padding(.top, viewport.safeAreaInsets.top)
                .padding(.leading, viewport.safeAreaInsets.leading)
                .padding(.trailing, viewport.safeAreaInsets.trailing)
                // Scroll the sky away with its header. The image bleeds behind
                // the status bar and fades before the text below the orb.
                .background(alignment: .top) {
                    if let landscape {
                        CBLandscape(phase: landscape)
                            .frame(height: min(320 + viewport.safeAreaInsets.top, viewport.size.height * 0.72))
                    }
                }
            }
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !flow.history.isEmpty {
            history
                .padding(.top, CBSpacing.xxl)
        }
    }

    // MARK: - Header

    private func header(_ phase: CBDayPhase) -> some View {
        BigHeader(
            "Flow", subtitle: "Talk. It's cleaned up and copied, ready to paste anywhere.",
            ink: phase.ink, inkMuted: phase.inkMuted
        )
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
                    .font(.cb(size: 15, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .contentTransition(.opacity)
                if flow.phase == .listening {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsed)
                            .font(.cbMono(size: 12))
                            .foregroundStyle(CBColors.muted)
                    }
                } else {
                    Text(hint)
                        .font(.cb(size: 12))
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
                .font(.cbDisplay(size: 22, weight: .regular))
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
                .font(.cbDisplay(size: 20, weight: .regular))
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
                    .font(.cb(size: 12, weight: .medium))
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
                        .font(.cb(size: 14))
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
            sectionLabel("Start from anywhere")
            Text("Dictate into any app, or talk to Obvee, without opening Collabute.")
                .font(CBTypography.callout)
                .foregroundStyle(CBColors.mutedStrong)
                .fixedSize(horizontal: false, vertical: true)
            if micStatus != .granted || !activitiesOn {
                VStack(spacing: 0) {
                    if micStatus != .granted {
                        checkRow("Flow needs the microphone", fixText: micStatus == .undetermined ? "Allow" : "Turn on") {
                            if micStatus == .undetermined {
                                Task {
                                    _ = await AVAudioApplication.requestRecordPermission()
                                    refreshSetup()
                                }
                            } else {
                                openSettings()
                            }
                        }
                    }
                    if micStatus != .granted && !activitiesOn { divider }
                    if !activitiesOn {
                        checkRow("Turn on Live Activities to see Flow from other apps", fixText: "Turn on") { openSettings() }
                    }
                }
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous).strokeBorder(CBColors.warning.opacity(0.35), lineWidth: 0.5))
            }
            FlowAnywhereCards()
        }
    }

    private var divider: some View {
        Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, 52)
    }

    private func checkRow(_ title: String, fixText: String, fix: @escaping () -> Void) -> some View {
        HStack(spacing: CBSpacing.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(CBColors.warning)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .font(.cb(size: 14, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(fixText, action: fix)
                .font(.cb(size: 13, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(CBColors.accent)
                .foregroundStyle(CBColors.onAccent)
        }
        .padding(.horizontal, CBSpacing.l)
        .padding(.vertical, CBSpacing.m)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
            .accessibilityAddTraits(.isHeader)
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
