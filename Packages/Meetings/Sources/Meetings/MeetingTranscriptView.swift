import DesignSystem
import SwiftUI

/// One speaker's turn: consecutive segments from the same speaker, merged.
struct TranscriptBlock: Identifiable, Hashable {
    let id: String
    let speakerKey: String
    let label: String?
    let isSelf: Bool
    let startTime: Double
    let segmentIds: [String]
    let text: String
}

/// Speaker names and colours, following desktop
/// (`meeting-transcript-view.tsx` labels, `lib/speaker-colors.ts` palette).
struct TranscriptSpeakers {
    let participants: [MeetingParticipant]
    let currentUserFirstName: String?

    /// Label order: display name → participant by id → the user for "me" →
    /// the other person in a two-person meeting → "Speaker N+1" for them-N.
    /// "room" gets no label.
    func label(for segment: TranscriptSegmentResponse) -> String? {
        if let name = segment.speakerDisplayName?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        if let id = segment.speakerId, let p = participants.first(where: { $0.id == id || $0.matchedUserId == id }) {
            return p.displayName
        }
        let raw = (segment.speakerLabel ?? "").lowercased()
        if raw == "me" { return currentUserFirstName ?? "You" }
        if raw == "room" || raw.isEmpty { return nil }
        if raw.hasPrefix("them") {
            // Two people: the one who isn't the user.
            if participants.count == 2,
               let other = participants.first(where: { Self.firstName($0.displayName) != currentUserFirstName }) {
                return other.displayName
            }
            if let n = Int(raw.replacingOccurrences(of: "them-", with: "")) { return "Speaker \(n + 1)" }
            return "Speaker"
        }
        return segment.speakerLabel
    }

    static func firstName(_ name: String) -> String? {
        name.split(separator: " ").first.map(String.init)
    }

    static func isSelf(_ segment: TranscriptSegmentResponse) -> Bool {
        segment.speakerLabel?.lowercased() == "me"
    }

    func blocks(_ segments: [TranscriptSegmentResponse]) -> [TranscriptBlock] {
        var out: [TranscriptBlock] = []
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let label = label(for: segment)
            let key = (label ?? segment.speakerLabel ?? "room").lowercased()
            if let last = out.last, last.speakerKey == key {
                out[out.count - 1] = TranscriptBlock(
                    id: last.id, speakerKey: key, label: last.label, isSelf: last.isSelf,
                    startTime: last.startTime, segmentIds: last.segmentIds + [segment.id],
                    text: last.text + " " + text
                )
            } else {
                out.append(TranscriptBlock(
                    id: segment.id, speakerKey: key, label: label, isSelf: Self.isSelf(segment),
                    startTime: segment.startTime, segmentIds: [segment.id], text: text
                ))
            }
        }
        return out
    }

    /// The user is always pearl; everyone else gets the next tone in order of
    /// first appearance.
    static func colors(for blocks: [TranscriptBlock]) -> [String: Color] {
        var colors: [String: Color] = [:]
        var next = 0
        for block in blocks where colors[block.speakerKey] == nil {
            if block.isSelf {
                colors[block.speakerKey] = CBColors.pearl
            } else {
                colors[block.speakerKey] = CBTones.speakers[next % CBTones.speakers.count]
                next += 1
            }
        }
        return colors
    }
}

struct MeetingTranscriptView: View {
    let blocks: [TranscriptBlock]
    var meetingStart: Date? = nil
    var durationSeconds: Double? = nil
    let fallbackText: String?
    let actionsBySegment: [String: [DetectedAction]]
    @Binding var focusSegmentId: String?
    let onAsk: (TranscriptBlock) -> Void
    let onActionTap: (DetectedAction) -> Void

    private var colors: [String: Color] { TranscriptSpeakers.colors(for: blocks) }

    var body: some View {
        if blocks.isEmpty {
            if let fallbackText, !fallbackText.isEmpty {
                Text(fallbackText)
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.horizontal, CBSpacing.page)
            } else {
                emptyState
            }
        } else {
            ScrollViewReader { proxy in
                LazyVStack(alignment: .leading, spacing: CBSpacing.l) {
                    legend
                    ForEach(blocks) { block in
                        blockView(block)
                            .id(block.id)
                    }
                }
                .padding(.horizontal, CBSpacing.page)
                .onChange(of: focusSegmentId) { _, id in
                    guard let id, let block = blocks.first(where: { $0.segmentIds.contains(id) }) else { return }
                    withAnimation(CBMotion.fast) { proxy.scrollTo(block.id, anchor: .center) }
                }
                .onAppear {
                    if let id = focusSegmentId, let block = blocks.first(where: { $0.segmentIds.contains(id) }) {
                        proxy.scrollTo(block.id, anchor: .center)
                    }
                }
            }
        }
    }

    private var legend: some View {
        let speakers = blocks.reduce(into: [(String, String)]()) { result, block in
            guard let label = block.label, !result.contains(where: { $0.0 == block.speakerKey }) else { return }
            result.append((block.speakerKey, label))
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CBSpacing.m) {
                ForEach(speakers, id: \.0) { key, label in
                    HStack(spacing: 6) {
                        Circle().fill(colors[key] ?? CBColors.muted).frame(width: 8, height: 8)
                        Text(label).font(.cb(size: 12, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
                    }
                }
            }
        }
        .padding(.bottom, CBSpacing.xs)
    }

    private func blockView(_ block: TranscriptBlock) -> some View {
        let highlighted = focusSegmentId.map(block.segmentIds.contains) ?? false
        let pending = block.segmentIds.flatMap { actionsBySegment[$0] ?? [] }
        return VStack(alignment: .leading, spacing: CBSpacing.s) {
            HStack(spacing: CBSpacing.s) {
                if let label = block.label {
                    Text(label)
                        .font(.cb(size: 13, weight: .semibold))
                        .foregroundStyle(colors[block.speakerKey] ?? CBColors.fg)
                }
                Text(Self.timestamp(Self.offset(block.startTime, meetingStart: meetingStart, durationSeconds: durationSeconds)))
                    .font(.cbMono(size: 11))
                    .foregroundStyle(CBColors.muted)
            }
            Text(block.text)
                .font(CBTypography.body)
                .foregroundStyle(CBColors.fg)
                .lineSpacing(4)
                .multilineTextAlignment(CBMarkdown.isRightToLeft(block.text) ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: CBMarkdown.isRightToLeft(block.text) ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(pending) { action in
                Button { onActionTap(action) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.cb(size: 11, weight: .semibold))
                        Text(action.proposal.title).font(.cb(size: 12, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(CBColors.accent)
                    .padding(.horizontal, CBSpacing.m)
                    .padding(.vertical, 6)
                    .background(CBColors.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(CBSpacing.m)
        .background(
            RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous)
                .fill(highlighted ? CBColors.accentSoft : Color.clear)
        )
        .padding(.horizontal, -CBSpacing.m)
        .contentShape(Rectangle())
        .contextMenu {
            Button { onAsk(block) } label: { Label("What can I do with this?", systemImage: "sparkles") }
            Button { UIPasteboard.general.string = block.text } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: CBSpacing.m) {
            Image(systemName: "text.quote").font(.cb(size: 24)).foregroundStyle(CBColors.muted)
            Text("No transcript yet").font(.cb(size: 14, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, CBSpacing.xxl)
    }

    /// A port of desktop's `normalizeTranscriptOffsetSeconds`: some transcripts
    /// store absolute Unix seconds (or milliseconds) instead of offsets.
    static func offset(_ raw: Double, meetingStart: Date?, durationSeconds: Double?) -> Double {
        guard raw.isFinite, raw >= 0 else { return 0 }
        let cap = (durationSeconds ?? 0) > 0 ? durationSeconds! + 120 : 8 * 3600
        var value = raw
        if value >= 1_000_000_000 {
            guard let meetingStart else { return 0 }
            value -= meetingStart.timeIntervalSince1970
        }
        if value > cap * 10 {
            let asSeconds = (value / 1000).rounded(.down)
            if asSeconds >= 0, asSeconds <= cap { value = asSeconds }
        }
        return max(0, min(value, cap)).rounded(.down)
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
