import SwiftUI
import DesignSystem

public struct ChatHomeScreen: View {
    @State private var session: ChatSession
    @State private var showOptions = false
    @State private var showHistory = false

    public init(session: ChatSession) {
        _session = State(initialValue: session)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BigHeader(
                    "Collabute",
                    subtitle: "Ask across every meeting, transcript and task"
                ) {
                    GlassPillButton(systemImage: "ellipsis") { showOptions = true }
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(session.messages) { m in
                                MessageBubble(message: m).id(m.id)
                            }
                            if session.messages.isEmpty, let headline = session.emptyStateHeadline {
                                emptyState(headline)
                            }
                            Color.clear.frame(height: 8).id(Self.bottomAnchor)
                        }
                        .padding(.top, 4)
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

                if case .failed(let msg) = session.status {
                    errorBanner(msg)
                }

                if !session.suggestions.isEmpty, session.messages.count < 3 {
                    suggestionRail
                }

                Composer(
                    placeholder: "Ask across all meetings…",
                    isStreaming: session.status == .streaming,
                    onSend: { session.send($0) },
                    onCancel: { session.cancel() }
                )
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)
            }
            .background(CBColors.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Options", isPresented: $showOptions, titleVisibility: .visible) {
                Button("Clear conversation", role: .destructive) {
                    session.clear()
                }
                Button("View history") {
                    showHistory = true
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showHistory) {
                ChatHistorySheet(
                    messages: session.messages,
                    conversationId: session.conversationId
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color(white: 0.07))
            }
        }
    }

    private static let bottomAnchor = "chat-bottom"

    private func emptyState(_ headline: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 28))
                .foregroundStyle(CBColors.accent)
            Text(headline)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 40)
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity)
    }

    private var suggestionRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(session.suggestions) { s in
                    Button { session.send(s.label) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: s.icon)
                                .foregroundStyle(CBColors.accent)
                            Text(s.label)
                                .foregroundStyle(.white)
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
}

private struct ChatHistorySheet: View {
    let messages: [ChatMessage]
    let conversationId: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                CBColors.bg.ignoresSafeArea()
                if messages.isEmpty {
                    emptyHistory
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let conversationId {
                                Text("Conversation \(conversationId)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(CBColors.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .padding(.bottom, 2)
                            }

                            ForEach(messages) { message in
                                historyRow(message)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .padding(.bottom, 28)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top) {
                historyHeader
            }
        }
    }

    private var historyHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("History")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(messages.count) message\(messages.count == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(CBColors.bg)
    }

    private var emptyHistory: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 28))
                .foregroundStyle(CBColors.muted)
            Text("No conversation history")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text("Messages from this chat will appear here.")
                .font(.system(size: 12))
                .foregroundStyle(CBColors.muted)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func historyRow(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(message.role == .user ? "You" : "Collabute")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(message.role == .user ? CBColors.accent : CBColors.mutedStrong)
                Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(CBColors.muted)
                if message.isStreaming {
                    Text("Streaming")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CBColors.warning)
                }
            }
            Text(message.text.isEmpty ? "No content yet." : message.text)
                .font(.system(size: 13.5))
                .foregroundStyle(CBColors.fgSoft)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                )
        )
    }
}

public extension ChatSession {
    /// Default set of suggestion chips shown on the global chat home.
    static var homeSuggestions: [Suggestion] {
        homeSuggestions(organizationName: nil)
    }

    static func homeSuggestions(organizationName: String?) -> [Suggestion] {
        let meetingOwner = normalizedOrganizationName(organizationName) ?? "organization"
        return [
            .init(icon: "sparkles",         label: "Summarize today"),
            .init(icon: "checkmark.circle", label: "What's blocking me?"),
            .init(icon: "video.fill",       label: "Last \(meetingOwner) meeting"),
            .init(icon: "calendar",         label: "Prep for Friday"),
        ]
    }

    private static func normalizedOrganizationName(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
