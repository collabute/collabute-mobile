import DesignSystem
import SwiftUI

/// Overview: the brief ("The short version"), live while it's being written,
/// then smart actions and the trail, as on desktop.
struct MeetingOverviewView: View {
    let brief: String?
    let isStreaming: Bool
    let streamError: String?
    let isProcessing: Bool
    var isLive = false
    let canRegenerate: Bool
    let isRegenerating: Bool
    let actions: [DetectedAction]
    let busyActionIds: Set<String>
    let trail: MeetingTrailResponse?
    let qualitySignals: [MeetingQualitySignal]
    let onRegenerate: () -> Void
    let onApprove: (DetectedAction) -> Void
    let onDismiss: (DetectedAction) -> Void
    let onQuoteTap: (DetectedAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CBSpacing.xl) {
            briefSection
            if !actions.isEmpty { actionsSection }
            if let trail, !(trail.threads.isEmpty && trail.meetingSteps.isEmpty) { trailSection(trail) }
        }
        .padding(.horizontal, CBSpacing.page)
    }

    // MARK: - Brief

    private var briefSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            HStack {
                sectionLabel("The short version")
                Spacer()
                if canRegenerate, brief != nil, !isStreaming {
                    Button(action: onRegenerate) {
                        HStack(spacing: 4) {
                            if isRegenerating { ProgressView().controlSize(.mini).tint(CBColors.muted) }
                            Text(isRegenerating ? "Rewriting…" : "Regenerate")
                        }
                        .font(.cb(size: 12, weight: .medium))
                        .foregroundStyle(CBColors.muted)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .disabled(isRegenerating)
                    .accessibilityLabel(isRegenerating ? "Rewriting the summary" : "Regenerate summary")
                }
            }
            if let brief, !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                CBMarkdown(brief, isStreaming: isStreaming)
                if isStreaming {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(CBColors.accent)
                        Text("Writing…").font(.cb(size: 12)).foregroundStyle(CBColors.muted)
                    }
                }
            } else if let streamError {
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    Text(streamError).font(.cb(size: 13)).foregroundStyle(CBColors.destructive)
                    if canRegenerate {
                        Button("Try again", action: onRegenerate)
                            .font(.cb(size: 13, weight: .semibold))
                            .foregroundStyle(CBColors.accent)
                    }
                }
            } else if isLive {
                HStack(spacing: 6) {
                    Circle().fill(CBColors.record).frame(width: 6, height: 6)
                    Text("Recording in progress. The notes are written when the meeting ends.")
                        .font(.cb(size: 13)).foregroundStyle(CBColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if isProcessing || isStreaming {
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(CBColors.accent)
                        Text("Writing up the notes…").font(.cb(size: 13)).foregroundStyle(CBColors.muted)
                    }
                    SkeletonBlock(height: 12).frame(maxWidth: 280)
                    SkeletonBlock(height: 12).frame(maxWidth: 240)
                    SkeletonBlock(height: 12).frame(maxWidth: 260)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Writing up the notes")
            } else {
                Text("No summary for this meeting.")
                    .font(.cb(size: 13)).foregroundStyle(CBColors.muted)
            }
            if !qualitySignals.isEmpty, brief != nil {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(qualitySignals, id: \.self) { signal in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(color(for: signal.severity)).frame(width: 6, height: 6)
                            Text(signal.message).font(.cb(size: 12)).foregroundStyle(CBColors.mutedStrong)
                        }
                    }
                }
                .padding(.top, CBSpacing.xs)
            }
        }
    }

    private func color(for severity: String) -> Color {
        switch severity {
        case "positive": return CBColors.success
        case "warning": return CBColors.warning
        default: return CBColors.muted
        }
    }

    // MARK: - Actions

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("Suggested actions")
            ForEach(actions) { action in
                actionCard(action)
            }
        }
    }

    private func actionCard(_ action: DetectedAction) -> some View {
        let busy = busyActionIds.contains(action.id)
        return VStack(alignment: .leading, spacing: CBSpacing.s) {
            HStack(spacing: CBSpacing.s) {
                Text(action.intentLabel.uppercased())
                    .font(.cb(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(CBColors.accent)
                if let destination = action.proposal.destination {
                    Text("· \(destination.capitalized)").font(.cb(size: 11)).foregroundStyle(CBColors.muted)
                }
                Spacer()
                if !action.isPending {
                    Text(statusLabel(action.status)).font(.cb(size: 11, weight: .medium)).foregroundStyle(CBColors.success)
                }
            }
            Text(action.proposal.title)
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .fixedSize(horizontal: false, vertical: true)
            if !action.span.quote.isEmpty {
                Button { onQuoteTap(action) } label: {
                    HStack(alignment: .top, spacing: CBSpacing.s) {
                        Rectangle().fill(CBColors.hairStrong).frame(width: 2)
                        Text("\u{201C}\(action.span.quote)\u{201D}")
                            .font(.cb(size: 13))
                            .foregroundStyle(CBColors.muted)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
                .buttonStyle(.plain)
            }
            if action.isPending {
                HStack(spacing: CBSpacing.s) {
                    Button { onApprove(action) } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().controlSize(.mini).tint(CBColors.bg) }
                            Text(action.approveLabel)
                        }
                        .font(.cb(size: 13, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .padding(.horizontal, CBSpacing.l)
                        .padding(.vertical, CBSpacing.s)
                        .frame(minHeight: 44)
                        .background(CBColors.fg, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    }
                    Button { onDismiss(action) } label: {
                        Text("Dismiss")
                            .font(.cb(size: 13, weight: .medium))
                            .foregroundStyle(CBColors.mutedStrong)
                            .padding(.horizontal, CBSpacing.m)
                            .padding(.vertical, CBSpacing.s)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dismiss \(action.proposal.title)")
                }
                .disabled(busy)
                .padding(.top, CBSpacing.xs)
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "EXECUTED": return "Done"
        case "APPROVED", "DISPATCHING": return "Working on it"
        default: return status.capitalized
        }
    }

    // MARK: - Trail

    private func trailSection(_ trail: MeetingTrailResponse) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("What happened next")
            ForEach(trail.threads) { thread in
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    Text(thread.origin.title)
                        .font(.cb(size: 14, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                    ForEach(Array(thread.steps.enumerated()), id: \.offset) { _, step in
                        stepRow(step)
                    }
                }
                .padding(CBSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
            if !trail.meetingSteps.isEmpty {
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    ForEach(Array(trail.meetingSteps.enumerated()), id: \.offset) { _, step in
                        stepRow(step)
                    }
                }
                .padding(CBSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func stepRow(_ step: MeetingTrailStep) -> some View {
        let row = HStack(spacing: CBSpacing.s) {
            Image(systemName: step.symbol)
                .font(.cb(size: 12, weight: .medium))
                .foregroundStyle(CBColors.muted)
                .frame(width: 18)
            Text(step.summary)
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.mutedStrong)
                .lineLimit(2)
            Spacer(minLength: 0)
            if step.link != nil {
                Image(systemName: "arrow.up.right").font(.cb(size: 11)).foregroundStyle(CBColors.muted)
            }
        }
        if let link = step.link, link.scheme == "https" || link.scheme == "http" {
            Link(destination: link) { row.frame(minHeight: 44) }
        } else {
            row
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}
