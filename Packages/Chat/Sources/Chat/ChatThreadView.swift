import DesignSystem
import SwiftUI

/// The messages of a conversation, with follow-up chips after the last answer.
/// Follows a streaming answer only while the reader is at the bottom; once
/// they scroll up, it stays put and offers a jump back down.
public struct ChatThreadView: View {
    @Bindable var conversation: ChatConversation
    var onConnect: ((String) -> Void)?
    var emptyState: AnyView?
    @State private var atBottom = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    public init(conversation: ChatConversation, onConnect: ((String) -> Void)? = nil, emptyState: AnyView? = nil) {
        self.conversation = conversation
        self.onConnect = onConnect
        self.emptyState = emptyState
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: CBSpacing.xl) {
                    if conversation.messages.isEmpty {
                        if conversation.isLoadingHistory {
                            ProgressView().tint(CBColors.muted).frame(maxWidth: .infinity).padding(.top, CBSpacing.xxl)
                                .accessibilityLabel("Loading conversation")
                        } else if let emptyState {
                            emptyState
                        }
                    }
                    ForEach(conversation.messages) { message in
                        Group {
                            if message.role == .user {
                                UserMessageView(message: message)
                            } else {
                                AssistantMessageView(message: message, conversation: conversation, onConnect: onConnect)
                                    .equatable()
                            }
                        }
                        .id(message.id)
                    }
                    if conversation.canRetry {
                        Button { conversation.retry() } label: {
                            Label("Try again", systemImage: "arrow.clockwise")
                                .font(.cb(size: 13, weight: .semibold))
                                .foregroundStyle(CBColors.fg)
                                .padding(.horizontal, CBSpacing.m)
                                .frame(minHeight: 44)
                                .background(CBColors.secondary, in: Capsule())
                        }
                        .buttonStyle(.cbPress())
                    }
                    if !conversation.followUps.isEmpty, !conversation.isStreaming {
                        FollowUpChips(suggestions: conversation.followUps) { conversation.send($0) }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.top, CBSpacing.m)
                .padding(.bottom, CBSpacing.l)
                .cbReadableWidth()
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollDismissesKeyboard(.interactively)
            .dismissesKeyboardOnTap()
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 80
            } action: { _, isAtBottom in
                atBottom = isAtBottom
            }
            .onChange(of: TranscriptShape(conversation.messages)) { old, new in
                // Another conversation (opened, or reloaded from the server)
                // lands at its end without scrolling through it.
                if old.firstId != new.firstId {
                    proxy.scrollTo("bottom", anchor: .bottom)
                    return
                }
                // A question the user just asked always brings them down.
                let sentByUser = new.count > old.count && conversation.messages.dropLast().last?.role == .user
                guard atBottom || sentByUser else { return }
                if reduceMotion {
                    proxy.scrollTo("bottom", anchor: .bottom)
                } else {
                    withAnimation(CBMotion.fast) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .onChange(of: conversation.messages.last?.text.count) { _, _ in
                if atBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await conversation.recoverCutOffTurn() } }
            }
            .overlay(alignment: .bottom) {
                if !atBottom, !conversation.messages.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : CBMotion.fast) { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CBColors.fg)
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Scroll to latest")
                    .padding(.bottom, CBSpacing.s)
                    .transition(.opacity)
                }
            }
        }
    }
}

/// What tells a new message from a different conversation.
private struct TranscriptShape: Equatable {
    let firstId: String?
    let count: Int

    init(_ messages: [ChatMessage]) {
        firstId = messages.first?.id
        count = messages.count
    }
}

struct UserMessageView: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .trailing, spacing: CBSpacing.xs) {
            if !message.text.isEmpty {
                Text(message.text)
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .padding(.horizontal, CBSpacing.l)
                    .padding(.vertical, CBSpacing.m)
                    .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.l, style: .continuous))
                    .textSelection(.enabled)
                    .contextMenu {
                        Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                    }
            }
            ForEach(message.attachmentNames, id: \.self) { name in
                Label(name, systemImage: "paperclip")
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, CBSpacing.xxl)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You: \(message.text)")
    }
}

struct AssistantMessageView: View, Equatable {
    let message: ChatMessage
    let conversation: ChatConversation
    let onConnect: ((String) -> Void)?
    @State private var showReasoning = false
    @State private var showSteps = false

    /// The closure and the conversation never change for a row, so a row is
    /// redrawn only when its message does.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            if message.isReceipt {
                Label(message.text, systemImage: "checkmark.circle")
                    .font(.cb(size: 13, weight: .medium))
                    .foregroundStyle(CBColors.success)
            } else {
                if !message.reasoning.isEmpty { reasoning }
                steps
                ForEach(message.cards) { card in
                    ToolCardView(card: card, messageId: message.id, conversation: conversation, onConnect: onConnect)
                }
                if !message.text.isEmpty {
                    CBMarkdown(message.text, isStreaming: message.isStreaming)
                        .textSelection(.enabled)
                } else if message.isStreaming, message.cards.allSatisfy({ !$0.isLoading }), message.steps.isEmpty {
                    TypingDots()
                }
                if let error = message.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.cb(size: 13))
                        .foregroundStyle(CBColors.destructive)
                }
                if !message.isStreaming, !message.text.isEmpty {
                    actions
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button { UIPasteboard.general.string = message.text } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Copy answer")
            ShareLink(item: message.text) {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Share answer")
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(CBColors.muted)
        .buttonStyle(.plain)
        .padding(.leading, -12)
        .padding(.top, -CBSpacing.s)
    }

    private var reasoning: some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            Button { withAnimation(CBMotion.fast) { showReasoning.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(message.isStreaming && message.text.isEmpty ? "Thinking…" : "Thought it through")
                    Image(systemName: showReasoning ? "chevron.up" : "chevron.down").font(.cb(size: 10, weight: .semibold))
                }
                .font(.cb(size: 12, weight: .medium))
                .foregroundStyle(CBColors.muted)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showReasoning ? "Expanded" : "Collapsed")
            if showReasoning {
                Text(message.reasoning)
                    .font(.cb(size: 13))
                    .foregroundStyle(CBColors.muted)
                    .padding(.leading, CBSpacing.m)
                    .overlay(alignment: .leading) { Rectangle().fill(CBColors.hairStrong).frame(width: 2) }
            }
        }
    }

    @ViewBuilder
    private var steps: some View {
        if !message.steps.isEmpty {
            if message.isStreaming, let current = message.steps.last {
                HStack(spacing: CBSpacing.s) {
                    ProgressView().controlSize(.mini).tint(CBColors.accent)
                    Text(current.label).font(.cb(size: 13)).foregroundStyle(CBColors.muted).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: CBSpacing.xs) {
                    Button { withAnimation(CBMotion.fast) { showSteps.toggle() } } label: {
                        HStack(spacing: 4) {
                            Text("\(message.steps.count) step\(message.steps.count == 1 ? "" : "s")")
                            Image(systemName: showSteps ? "chevron.up" : "chevron.down").font(.cb(size: 10, weight: .semibold))
                        }
                        .font(.cb(size: 12, weight: .medium))
                        .foregroundStyle(CBColors.muted)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showSteps ? "Expanded" : "Collapsed")
                    if showSteps {
                        ForEach(message.steps, id: \.id) { step in
                            HStack(spacing: CBSpacing.s) {
                                Image(systemName: step.status == "error" ? "xmark.circle" : "checkmark.circle")
                                    .foregroundStyle(step.status == "error" ? CBColors.destructive : CBColors.muted)
                                    .accessibilityLabel(step.status == "error" ? "Failed" : "Done")
                                Text(step.label).foregroundStyle(CBColors.mutedStrong)
                            }
                            .font(.cb(size: 12))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

struct FollowUpChips: View {
    let suggestions: [String]
    let onTap: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            ForEach(suggestions, id: \.self) { suggestion in
                Button { onTap(suggestion) } label: {
                    HStack(spacing: CBSpacing.s) {
                        Image(systemName: "arrow.turn.down.right").font(.cb(size: 11, weight: .medium))
                            .accessibilityHidden(true)
                        Text(suggestion).multilineTextAlignment(.leading)
                    }
                    .font(.cb(size: 13, weight: .medium))
                    .foregroundStyle(CBColors.fgSoft)
                    .padding(.horizontal, CBSpacing.m)
                    .padding(.vertical, CBSpacing.s)
                    .frame(minHeight: 44)
                    .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
                }
                .buttonStyle(.cbPress())
                .accessibilityHint("Asks this as your next question")
            }
        }
    }
}

struct TypingDots: View {
    @State private var phase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(CBColors.muted)
                    .frame(width: 5, height: 5)
                    .opacity(reduceMotion ? 0.7 : 0.35 + 0.65 * max(0, sin(phase + Double(i) * 0.9)))
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Writing")
    }
}
