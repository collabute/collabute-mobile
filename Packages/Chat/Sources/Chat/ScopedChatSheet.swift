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
            .buttonStyle(.plain)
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
            .onChange(of: session.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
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
                    .buttonStyle(.plain)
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
    static func meetingSession(
        client: ChatClient,
        meetingId: String,
        meetingTitle: String,
        aiOptionsProvider: @escaping @MainActor () -> ChatAIOptions = { ChatAIOptions() }
    ) -> ChatSession {
        ChatSession(
            client: client,
            endpoint: .meeting(id: meetingId),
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
            emptyStateHeadline: "Ask about this meeting",
            aiOptionsProvider: aiOptionsProvider
        )
    }

    /// Pre-seeded task-scoped session.
    static func taskSession(
        client: ChatClient,
        taskId: String,
        taskTitle: String,
        providerType: String,
        aiOptionsProvider: @escaping @MainActor () -> ChatAIOptions = { ChatAIOptions() }
    ) -> ChatSession {
        ChatSession(
            client: client,
            endpoint: .task(id: taskId),
            providerType: providerType,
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
            emptyStateHeadline: "Ask about this task",
            aiOptionsProvider: aiOptionsProvider
        )
    }
}
