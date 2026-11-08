import DesignSystem
import SwiftUI

/// The messages of a conversation, with follow-up chips after the last answer.
public struct ChatThreadView: View {
    @Bindable var conversation: ChatConversation
    var onConnect: ((String) -> Void)?
    var emptyState: AnyView?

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
                            }
                        }
                        .id(message.id)
                    }
                    if !conversation.followUps.isEmpty, !conversation.isStreaming {
                        FollowUpChips(suggestions: conversation.followUps) { conversation.send($0) }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.top, CBSpacing.m)
                .padding(.bottom, CBSpacing.l)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversation.messages.count) { _, _ in
                withAnimation(CBMotion.fast) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: conversation.messages.last?.text.count) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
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
            }
            ForEach(message.attachmentNames, id: \.self) { name in
                Label(name, systemImage: "paperclip")
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, CBSpacing.xxl)
    }
}

struct AssistantMessageView: View {
    let message: ChatMessage
    let conversation: ChatConversation
    let onConnect: ((String) -> Void)?
    @State private var showReasoning = false
    @State private var showSteps = false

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
                    CBMarkdown(message.text)
                        .textSelection(.enabled)
                } else if message.isStreaming, message.cards.allSatisfy({ !$0.isLoading }), message.steps.isEmpty {
                    TypingDots()
                }
                if let error = message.error {
                    Text(error).font(.cb(size: 13)).foregroundStyle(CBColors.destructive)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            }
            .buttonStyle(.plain)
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
                    Text(current.label).font(.cb(size: 13)).foregroundStyle(CBColors.muted).lineLimit(1)
                }
            } else {
                VStack(alignment: .leading, spacing: CBSpacing.xs) {
                    Button { withAnimation(CBMotion.fast) { showSteps.toggle() } } label: {
                        HStack(spacing: 4) {
                            Text("\(message.steps.count) step\(message.steps.count == 1 ? "" : "s")")
                            Image(systemName: showSteps ? "chevron.up" : "chevron.down").font(.cb(size: 10, weight: .semibold))
                        }
                        .font(.cb(size: 12, weight: .medium))
                        .foregroundStyle(CBColors.muted)
                    }
                    .buttonStyle(.plain)
                    if showSteps {
                        ForEach(message.steps, id: \.id) { step in
                            HStack(spacing: CBSpacing.s) {
                                Image(systemName: step.status == "error" ? "xmark.circle" : "checkmark.circle")
                                    .foregroundStyle(step.status == "error" ? CBColors.destructive : CBColors.muted)
                                Text(step.label).foregroundStyle(CBColors.mutedStrong)
                            }
                            .font(.cb(size: 12))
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
                        Text(suggestion).multilineTextAlignment(.leading)
                    }
                    .font(.cb(size: 13, weight: .medium))
                    .foregroundStyle(CBColors.fgSoft)
                    .padding(.horizontal, CBSpacing.m)
                    .padding(.vertical, CBSpacing.s)
                    .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct TypingDots: View {
    @State private var phase = 0.0
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(CBColors.muted)
                    .frame(width: 5, height: 5)
                    .opacity(0.35 + 0.65 * max(0, sin(phase + Double(i) * 0.9)))
            }
        }
        .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 } }
        .accessibilityLabel("Writing")
    }
}
