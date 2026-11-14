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
    let isRightToLeft: Bool
}

/// Blocks plus what each needs to draw, worked out once per transcript.
struct TranscriptLayout {
    let blocks: [TranscriptBlock]
    let colors: [String: Color]
    let legend: [(key: String, label: String)]
    private let blockIdBySegment: [String: String]

    init(blocks: [TranscriptBlock]) {
        self.blocks = blocks
        colors = TranscriptSpeakers.colors(for: blocks)
        var seen = Set<String>()
        var legend: [(key: String, label: String)] = []
        var index: [String: String] = [:]
        for block in blocks {
            for id in block.segmentIds { index[id] = block.id }
            if let label = block.label, seen.insert(block.speakerKey).inserted {
                legend.append((block.speakerKey, label))
            }
        }
        self.legend = legend
        blockIdBySegment = index
    }

    func blockId(containing segmentId: String) -> String? {
        blockIdBySegment[segmentId]
    }
}

/// Speaker names and colours, following desktop's saved transcript
/// (`resolveSavedSpeakerLabel` and `formatSpeaker` in
/// meeting-transcript-view.tsx and lib/speaker-colors.ts).
struct TranscriptSpeakers {
    let participants: [MeetingParticipant]
    var participantsPreview: [MeetingParticipantPreview] = []
    let currentUserFirstName: String?

    /// Label order: the server's display name (meeting-room voices are named
    /// there) → the participant the speaker was matched to → the user for
    /// "me" → the outside person in a two-person meeting → "Speaker N+1" for
    /// them-N. A "room" line has no label; anything else unknown is "Speaker".
    func label(for segment: TranscriptSegmentResponse) -> String? {
        if let name = segment.speakerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if let id = segment.speakerId, !id.isEmpty,
           let p = participants.first(where: { $0.matchedUserId == id || $0.id == id }) {
            return p.displayName
        }
        let raw = (segment.speakerLabel ?? "").trimmingCharacters(in: .whitespaces)
        switch raw.lowercased() {
        case "me": return currentUserFirstName ?? "You"
        case "room": return nil
        case "", "unknown": return "Speaker"
        default: break
        }
        if raw.lowercased().hasPrefix("them-") {
            if let counterpart { return counterpart }
            if let n = Int(raw.dropFirst(5)) { return "Speaker \(n + 1)" }
            return "Speaker"
        }
        return raw
    }

    /// Desktop's `externalCounterpartLabel`: with exactly two participants,
    /// the one who isn't a Collabute user; or, with one participant and two
    /// invitees, the invitee who isn't that participant.
    var counterpart: String? {
        if participants.count == 2, let other = participants.first(where: { ($0.matchedUserId ?? "").isEmpty }) {
            return other.displayName
        }
        if participants.count == 1, participantsPreview.count == 2 {
            let email = participants[0].email?.lowercased()
            if let other = participantsPreview.first(where: { $0.email?.lowercased() != email }) {
                return other.displayName ?? other.email
            }
        }
        return nil
    }

    static func isSelf(_ segment: TranscriptSegmentResponse) -> Bool {
        segment.speakerLabel?.lowercased() == "me"
    }

    /// Consecutive lines from one speaker become one block, in the order the
    /// server sent them. Lines that settled empty are dropped.
    @MainActor
    func blocks(_ segments: [TranscriptSegmentResponse]) -> [TranscriptBlock] {
        var out: [TranscriptBlock] = []
        var texts: [String] = []
        var ids: [String] = []

        func flush() {
            guard let last = out.popLast() else { return }
            let text = texts.joined(separator: " ")
            out.append(TranscriptBlock(
                id: last.id, speakerKey: last.speakerKey, label: last.label, isSelf: last.isSelf,
                startTime: last.startTime, segmentIds: ids, text: text,
                isRightToLeft: CBMarkdown.isRightToLeft(text)
            ))
        }

        for segment in segments {
            let text = segment.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !text.isEmpty else { continue }
            let label = label(for: segment)
            let key = (label ?? "room").lowercased()
            if let last = out.last, last.speakerKey == key {
                texts.append(text)
                ids.append(segment.id)
                continue
            }
            flush()
            out.append(TranscriptBlock(
                id: segment.id, speakerKey: key, label: label, isSelf: Self.isSelf(segment),
                startTime: segment.startTime, segmentIds: [], text: "", isRightToLeft: false
            ))
            texts = [text]
            ids = [segment.id]
        }
        flush()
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
    let layout: TranscriptLayout
    var meetingStart: Date? = nil
    var durationSeconds: Double? = nil
    let fallbackText: String?
    var state: MeetingDetailStore.TranscriptState = .loaded
    var isLive = false
    var isMeetingRoom = false
    let actionsBySegment: [String: [DetectedAction]]
    @Binding var focusSegmentId: String?
    let onAsk: (TranscriptBlock) -> Void
    let onActionTap: (DetectedAction) -> Void
    var onRetry: () -> Void = {}

    var body: some View {
        if layout.blocks.isEmpty {
            if let fallbackText, !fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
                    if isMeetingRoom { roomNote }
                    legend
                    ForEach(layout.blocks) { block in
                        blockView(block)
                            .id(block.id)
                    }
                }
                .padding(.horizontal, CBSpacing.page)
                .onChange(of: focusSegmentId) { _, id in
                    guard let id, let blockId = layout.blockId(containing: id) else { return }
                    withAnimation(CBMotion.fast) { proxy.scrollTo(blockId, anchor: .center) }
                }
                .onAppear {
                    if let id = focusSegmentId, let blockId = layout.blockId(containing: id) {
                        proxy.scrollTo(blockId, anchor: .center)
                    }
                }
            }
        }
    }

    private var roomNote: some View {
        Text(MeetingMode.roomExplanation)
            .font(CBTypography.footnote)
            .foregroundStyle(CBColors.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var legend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CBSpacing.m) {
                ForEach(layout.legend, id: \.key) { entry in
                    HStack(spacing: 6) {
                        Circle().fill(layout.colors[entry.key] ?? CBColors.muted).frame(width: 8, height: 8)
                        Text(entry.label).font(.cb(size: 12, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
                    }
                }
            }
        }
        .padding(.bottom, CBSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Speakers: \(layout.legend.map(\.label).joined(separator: ", "))")
    }

    private func blockView(_ block: TranscriptBlock) -> some View {
        let highlighted = focusSegmentId.map(block.segmentIds.contains) ?? false
        let pending = block.segmentIds.flatMap { actionsBySegment[$0] ?? [] }
        let time = Self.timestampLabel(
            offset: Self.offset(block.startTime, meetingStart: meetingStart, durationSeconds: durationSeconds),
            meetingStart: meetingStart
        )
        return VStack(alignment: .leading, spacing: CBSpacing.s) {
            VStack(alignment: .leading, spacing: CBSpacing.s) {
                HStack(spacing: CBSpacing.s) {
                    if let label = block.label {
                        Text(label)
                            .font(.cb(size: 13, weight: .semibold))
                            .foregroundStyle(layout.colors[block.speakerKey] ?? CBColors.fg)
                    }
                    Text(time)
                        .font(.cbMono(size: 11))
                        .foregroundStyle(CBColors.muted)
                }
                Text(block.text)
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .lineSpacing(4)
                    .multilineTextAlignment(block.isRightToLeft ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: block.isRightToLeft ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(block.label ?? "Room"), \(time). \(block.text)")
            .accessibilityAction(named: "What can I do with this?") { onAsk(block) }
            .accessibilityAction(named: "Copy") { UIPasteboard.general.string = block.text }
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
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suggested action: \(action.proposal.title)")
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

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: CBSpacing.m) {
            switch state {
            case .loading:
                ProgressView().tint(CBColors.muted)
                Text("Loading the transcript…").font(.cb(size: 14)).foregroundStyle(CBColors.muted)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle").font(.cb(size: 22)).foregroundStyle(CBColors.warning)
                Text("Couldn't load the transcript").font(.cb(size: 14, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
                Text(message).font(.cb(size: 13)).foregroundStyle(CBColors.muted).multilineTextAlignment(.center)
                Button("Try again", action: onRetry)
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(minHeight: 44)
            case .loaded, .missing:
                Image(systemName: isLive ? "waveform" : "text.quote").font(.cb(size: 24)).foregroundStyle(CBColors.muted)
                Text(isLive ? "Recording in progress" : "No transcript yet")
                    .font(.cb(size: 14, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
                if isLive {
                    Text("The transcript appears here when the meeting ends.")
                        .font(.cb(size: 13)).foregroundStyle(CBColors.muted).multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CBSpacing.page)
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

    /// Desktop's `formatTranscriptBlockTimestamp`: the clock time the line
    /// was said when the meeting's start is known (with the day when it ran
    /// past midnight), otherwise the time into the meeting.
    static func timestampLabel(offset: Double, meetingStart: Date?, calendar: Calendar = .current) -> String {
        guard let meetingStart else { return timestamp(offset) }
        let at = meetingStart.addingTimeInterval(max(0, offset.rounded(.down)))
        if calendar.isDate(at, inSameDayAs: meetingStart) {
            return at.formatted(date: .omitted, time: .shortened)
        }
        return at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
