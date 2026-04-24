import SwiftUI
import DesignSystem

public struct ChatHomeScreen: View {
    @State private var session: ChatSession
    @State private var showOptions = false

    public init(session: ChatSession) {
        _session = State(initialValue: session)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BigHeader(
                    "AI Chat",
                    subtitle: "Ask across every meeting, transcript and task"
                ) {
                    GlassPillButton(systemImage: "ellipsis") { showOptions = true }
                }
                .confirmationDialog("Options", isPresented: $showOptions, titleVisibility: .visible) {
                    Button("Clear conversation") { session.clear() }
                    Button("View history") {}
                    Button("Cancel", role: .cancel) {}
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
                    .onChange(of: session.messages.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) {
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
}

public extension ChatSession {
    /// Default set of suggestion chips shown on the global chat home.
    static let homeSuggestions: [Suggestion] = [
        .init(icon: "sparkles",         label: "Summarize today"),
        .init(icon: "checkmark.circle", label: "What's blocking me?"),
        .init(icon: "video.fill",       label: "Last Acme meeting"),
        .init(icon: "calendar",         label: "Prep for Friday"),
    ]
}
