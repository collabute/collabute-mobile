import AVFoundation
import DesignSystem
import SwiftUI

/// Flow inside the app: talk, and the cleaned-up text is copied. The same
/// controller runs from the Action Button, Control Center and Siri.
public struct FlowScreen: View {
    @Bindable var flow: FlowController
    @State private var copiedId: UUID?

    public init(flow: FlowController) {
        self.flow = flow
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CBSpacing.xl) {
                    header
                    recordCard
                    if !flow.history.isEmpty { historySection }
                    setupSection
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.bottom, CBSpacing.xxl)
            }
            .background(CBColors.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            // Ask for the microphone here, in the foreground: a press of the
            // Action Button starts Flow in the background, where iOS can't ask.
            .task {
                if AVAudioApplication.shared.recordPermission == .undetermined {
                    _ = await AVAudioApplication.requestRecordPermission()
                }
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            Text("Flow")
                .font(CBTypography.largeTitle)
                .tracking(-0.5)
                .foregroundStyle(CBColors.fg)
            Text("Talk, and Collabute copies the cleaned-up text so you can paste it anywhere.")
                .font(CBTypography.body)
                .foregroundStyle(CBColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, CBSpacing.l)
    }

    private var recordCard: some View {
        VStack(spacing: CBSpacing.l) {
            Button {
                Task { await flow.toggle() }
            } label: {
                ZStack {
                    Circle()
                        .fill(flow.phase.isActive ? CBColors.accent : CBColors.fg)
                        .frame(width: 88, height: 88)
                    Image(systemName: icon)
                        .font(.cb(size: 30, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(.cbPress(scale: 0.95, pressedOpacity: 0.9))
            .disabled(flow.phase == .finishing || flow.phase == .starting)
            .accessibilityLabel(flow.phase.isActive ? "Stop Flow" : "Start Flow")

            Text(statusLine)
                .font(.cb(size: 13, weight: .medium))
                .foregroundStyle(statusColor)

            if !bodyText.isEmpty {
                Text(bodyText)
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(CBSpacing.l)
                    .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(CBSpacing.xl)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous)
                .strokeBorder(CBColors.hair, lineWidth: 0.5)
        )
        .animation(CBMotion.fast, value: flow.phase)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            HStack {
                sectionLabel("Recent")
                Spacer()
                Button("Clear") { flow.clearHistory() }
                    .font(.cb(size: 12, weight: .medium))
                    .foregroundStyle(CBColors.muted)
            }
            VStack(spacing: 0) {
                ForEach(flow.history) { entry in
                    Button {
                        flow.copy(entry)
                        copiedId = entry.id
                    } label: {
                        HStack(alignment: .top, spacing: CBSpacing.m) {
                            VStack(alignment: .leading, spacing: CBSpacing.xs) {
                                Text(entry.text)
                                    .font(.cb(size: 14))
                                    .foregroundStyle(CBColors.fg)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                Text(entry.date, format: .dateTime.hour().minute())
                                    .font(.cbMono(size: 11))
                                    .foregroundStyle(CBColors.muted)
                            }
                            Spacer(minLength: CBSpacing.s)
                            Image(systemName: copiedId == entry.id ? "checkmark" : "doc.on.doc")
                                .font(.cb(size: 13, weight: .medium))
                                .foregroundStyle(copiedId == entry.id ? CBColors.success : CBColors.muted)
                        }
                        .padding(.vertical, CBSpacing.m)
                        .padding(.horizontal, CBSpacing.l)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if entry.id != flow.history.last?.id {
                        Rectangle().fill(CBColors.hair).frame(height: 0.5).padding(.leading, CBSpacing.l)
                    }
                }
            }
            .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
        }
    }

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("Start Flow from anywhere")
            VStack(alignment: .leading, spacing: CBSpacing.m) {
                setupRow("button.vertical.left.press", "Action Button", "Settings › Action Button › Controls › Flow.")
                setupRow("switch.2", "Control Center", "Add the Flow control. It works from the Lock Screen too.")
                setupRow("mic", "Siri", "Say \u{201C}Start Flow in Collabute.\u{201D}")
            }
            .padding(CBSpacing.l)
            .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            Text("Press again to stop. The text is copied; paste it where you're typing.")
                .font(CBTypography.footnote)
                .foregroundStyle(CBColors.muted)
        }
    }

    private func setupRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: CBSpacing.m) {
            Image(systemName: symbol)
                .font(.cb(size: 15, weight: .medium))
                .foregroundStyle(CBColors.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg)
                Text(detail).font(.cb(size: 13)).foregroundStyle(CBColors.muted)
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
    }

    // MARK: - State text

    private var icon: String {
        switch flow.phase {
        case .listening, .starting: return "stop.fill"
        case .finishing: return "ellipsis"
        default: return "waveform"
        }
    }

    private var statusLine: String {
        switch flow.phase {
        case .idle: return "Tap to talk"
        case .starting: return "Starting…"
        case .listening: return "Listening. Tap to finish."
        case .finishing: return "Cleaning up…"
        case .copied: return "Copied. Paste it anywhere."
        case .failed(let message): return message
        }
    }

    private var statusColor: Color {
        switch flow.phase {
        case .failed: return CBColors.destructive
        case .copied: return CBColors.success
        default: return CBColors.muted
        }
    }

    private var bodyText: String {
        switch flow.phase {
        case .copied(let text): return text
        case .listening, .finishing: return flow.liveText
        default: return ""
        }
    }
}
