import SwiftUI
import DesignSystem

/// Bottom-anchored 82%-height glass sheet that hosts a scoped `ChatSession`.
/// Used by both the meeting detail AI dock and the task detail AI dock.
public struct ScopedChatSheet: View {
    @State private var session: ChatSession
    let title: String
    let subtitle: String
    let attachChipLabel: String?
    var onDismiss: () -> Void

    public init(
        session: ChatSession,
        title: String,
        subtitle: String,
        attachChipLabel: String? = nil,
        onDismiss: @escaping () -> Void
    ) {
        _session = State(initialValue: session)
        self.title = title
        self.subtitle = subtitle
        self.attachChipLabel = attachChipLabel
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            grabber
            header
            messages
            if case .failed(let msg) = session.status { errorBanner(msg) }
            if !session.suggestions.isEmpty, session.messages.filter({ $0.role == .user }).isEmpty {
                suggestionRail
            }
            Composer(
                placeholder: "Ask about this \(session.endpoint.scopeWord)…",
                isStreaming: session.status == .streaming,
                attachChipLabel: attachChipLabel,
                onSend: { session.send($0) },
                onCancel: { session.cancel() }
            )
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(sheetBackground)
    }

    // MARK: - Pieces

    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(0.25))
            .frame(width: 38, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 10)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 12))
                .foregroundStyle(CBColors.mutedStrong)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .overlay(Circle().strokeBorder(CBColors.hair, lineWidth: 0.5))
                )
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(CBColors.muted)
                    .lineLimit(1)
            }
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(session.messages) { m in
                        MessageBubble(message: m).id(m.id)
                    }
                    Color.clear.frame(height: 8).id(Self.bottomAnchor)
                }
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { dismissKeyboard() })
            .onChange(of: session.messages.count) { _, _ in
                withAnimation(CBMotion.fast) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
            .onChange(of: session.messages.last?.text) { _, _ in
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
        }
    }

    private var suggestionRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(session.suggestions) { s in
                    Button { session.send(s.label) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: s.icon)
                                .foregroundStyle(CBColors.accent)
                            Text(s.label).foregroundStyle(.white)
                        }
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.cbPress(scale: 0.965, pressedOpacity: 0.86))
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 4)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xfca5a5))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xfca5a5))
                .lineLimit(2)
            Spacer()
            Button("Retry") { session.retry() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(CBColors.accent, in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(CBColors.record.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(CBColors.record.opacity(0.3), lineWidth: 0.5)
                )
        )
        .padding(.horizontal, 16)
    }

    private var sheetBackground: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 28, bottomLeadingRadius: 0,
            bottomTrailingRadius: 0, topTrailingRadius: 28
        )
        .fill(Color(white: 0.07))
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 28, bottomLeadingRadius: 0,
                bottomTrailingRadius: 0, topTrailingRadius: 28
            )
            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .ignoresSafeArea(edges: .bottom)
    }

    /// Sheet height is driven by `.presentationDetents([.fraction(0.82)])` on
    /// the presenting view. This constant is only used for the internal layout
    /// math and is intentionally generous.
    private var sheetHeight: CGFloat { .infinity }

    private static let bottomAnchor = "scoped-chat-bottom"
}

private extension ChatClient.Endpoint {
    var scopeWord: String {
        switch self {
        case .general:   return "anything"
        case .meeting:   return "meeting"
        case .task:      return "task"
        }
    }
}

// MARK: - Factories

public extension ChatSession {
    /// Pre-seeded meeting-scoped session.
    ///
    /// `brief` is the AI-generated summary; `transcriptExcerpt` is the tail of
    /// the transcript (most recent ~6k chars — closing remarks usually carry
    /// decisions and action items). Both are sent as a leading context block
    /// on the FIRST turn only; the backend conversation history carries it
    /// forward on subsequent turns.
    static func meetingSession(
        client: ChatClient,
        meetingId: String,
        meetingTitle: String,
        brief: String? = nil,
        transcriptExcerpt: String? = nil,
        transcriptTotalLength: Int? = nil
    ) -> ChatSession {
        let context = buildMeetingContext(
            meetingId: meetingId,
            title: meetingTitle,
            brief: brief,
            transcriptExcerpt: transcriptExcerpt,
            transcriptTotalLength: transcriptTotalLength
        )
        return ChatSession(
            client: client,
            endpoint: .meeting(id: meetingId),
            firstTurnContext: context,
            seed: [
                .init(role: .assistant,
                      text: "Ask anything about **\(meetingTitle)** — decisions, quotes, next steps.",
                      source: meetingTitle)
            ],
            suggestions: [
                .init(icon: "flag.fill",     label: "Key decisions"),
                .init(icon: "checkmark",     label: "Action items"),
                .init(icon: "person.circle", label: "Who owns what?"),
            ],
            emptyStateHeadline: "Ask about this meeting"
        )
    }

    /// Pre-seeded task-scoped session.
    ///
    /// `description` and `insight` are sent as a leading context block on the
    /// first turn so the AI is anchored to THIS task, not a similarly-named
    /// one. The task backend additionally loads task context (title, status,
    /// comments, etc.) server-side, so this is belt-and-braces.
    static func taskSession(
        client: ChatClient,
        taskId: String,
        taskTitle: String,
        providerType: String,
        externalKey: String? = nil,
        description: String? = nil,
        insight: String? = nil,
        sourceMeetingTitle: String? = nil
    ) -> ChatSession {
        let context = buildTaskContext(
            taskId: taskId,
            title: taskTitle,
            externalKey: externalKey,
            description: description,
            insight: insight,
            sourceMeetingTitle: sourceMeetingTitle
        )
        return ChatSession(
            client: client,
            endpoint: .task(id: taskId),
            providerType: providerType,
            firstTurnContext: context,
            seed: [
                .init(role: .assistant,
                      text: "Ask anything about **\(taskTitle)** — status, owner, blockers.",
                      source: taskTitle)
            ],
            suggestions: [
                .init(icon: "clock",         label: "What's blocking it?"),
                .init(icon: "person.circle", label: "Who should help?"),
                .init(icon: "calendar",      label: "Can we ship on time?"),
            ],
            emptyStateHeadline: "Ask about this task"
        )
    }
}

// MARK: - Context builders

/// Last ~6k chars of the transcript — closing remarks usually contain
/// decisions and action items, and the backend `getMeetingTranscript` tool
/// is advertised below for the LLM to fetch the rest on demand.
private let meetingTranscriptExcerptCap = 6000

private func buildMeetingContext(
    meetingId: String,
    title: String,
    brief: String?,
    transcriptExcerpt: String?,
    transcriptTotalLength: Int?
) -> String? {
    let trimmedBrief = brief?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedExcerpt = transcriptExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines)
    if (trimmedBrief?.isEmpty ?? true) && (trimmedExcerpt?.isEmpty ?? true) {
        return nil
    }

    var lines: [String] = [
        "[SYSTEM CONTEXT — follow strictly]",
        "You are answering questions about THIS specific meeting. Treat it as the SOLE meeting in scope. Do not reference other meetings unless the user explicitly asks.",
        "",
        "Meeting: \"\(title)\" (id: \(meetingId))",
    ]

    if let b = trimmedBrief, !b.isEmpty {
        lines.append("")
        lines.append("Overview:")
        lines.append(b)
    }

    if let excerpt = trimmedExcerpt, !excerpt.isEmpty {
        let truncatedNote: String = {
            if let total = transcriptTotalLength, total > excerpt.count {
                return " (most recent \(excerpt.count) of \(total) chars; older portion omitted)"
            }
            return ""
        }()
        lines.append("")
        lines.append("Transcript excerpt\(truncatedNote):")
        lines.append(excerpt)
        lines.append("")
        lines.append("If you need verbatim quotes or detail outside this excerpt, call the `getMeetingTranscript` tool with this meetingId — the full transcript is available server-side.")
    } else {
        lines.append("")
        lines.append("Transcript: not loaded into this turn. Call the `getMeetingTranscript` tool with this meetingId if you need it.")
    }

    lines.append("[END SYSTEM CONTEXT]")
    return lines.joined(separator: "\n")
}

private func buildTaskContext(
    taskId: String,
    title: String,
    externalKey: String?,
    description: String?,
    insight: String?,
    sourceMeetingTitle: String?
) -> String? {
    let trimmedDesc = description?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedInsight = insight?.trimmingCharacters(in: .whitespacesAndNewlines)
    if (trimmedDesc?.isEmpty ?? true) && (trimmedInsight?.isEmpty ?? true) {
        return nil
    }

    var header = "Task: \"\(title)\""
    if let key = externalKey, !key.isEmpty { header += " [\(key)]" }
    header += " (id: \(taskId))"

    var lines: [String] = [
        "[SYSTEM CONTEXT — follow strictly]",
        "You are answering questions about THIS specific task. Treat it as the SOLE task in scope. Do not reference other tasks unless the user explicitly asks.",
        "",
        header,
    ]

    if let src = sourceMeetingTitle, !src.isEmpty {
        lines.append("Source meeting: \(src)")
    }

    if let d = trimmedDesc, !d.isEmpty {
        lines.append("")
        lines.append("Description:")
        lines.append(d)
    }

    if let ins = trimmedInsight, !ins.isEmpty {
        lines.append("")
        lines.append("Existing AI insight:")
        lines.append(ins)
    }

    lines.append("[END SYSTEM CONTEXT]")
    return lines.joined(separator: "\n")
}

/// Tail-trim the transcript to a sane size for first-turn context.
/// Closing remarks are usually where decisions and action items live.
public func meetingTranscriptExcerpt(from fullText: String?) -> String? {
    guard let text = fullText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
        return nil
    }
    if text.count <= meetingTranscriptExcerptCap { return text }
    let tail = text.suffix(meetingTranscriptExcerptCap)
    return String(tail)
}
