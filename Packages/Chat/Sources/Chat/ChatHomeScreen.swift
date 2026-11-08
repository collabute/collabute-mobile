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
        let phase = CBDayPhase.current()
        let onField = session.messages.isEmpty
        NavigationStack {
            VStack(spacing: 0) {
                BigHeader(
                    onField ? Self.greeting(for: phase) : "Collabute",
                    subtitle: onField
                        ? (session.emptyStateHeadline ?? "Ask across every meeting, transcript and task")
                        : "Ask across every meeting, transcript and task",
                    ink: onField ? phase.ink : CBColors.fg,
                    inkMuted: onField ? phase.inkMuted : CBColors.muted
                ) {
                    GlassPillButton(systemImage: "ellipsis") { showOptions = true }
                }
                .padding(.top, onField ? CBSpacing.l : 0)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            ForEach(session.messages) { m in
                                MessageBubble(message: m).id(m.id)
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
            .background(alignment: .top) {
                ZStack(alignment: .top) {
                    CBColors.bg
                    // The field greets you on an empty conversation, like desktop Home.
                    if onField {
                        CBLandscape(phase: phase)
                            .frame(height: 520)
                            .transition(.opacity)
                    }
                }
                .ignoresSafeArea()
                .animation(CBMotion.fast, value: onField)
            }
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
                .presentationBackground(CBColors.cardElev)
            }
        }
    }

    private static let bottomAnchor = "chat-bottom"

    private static func greeting(for phase: CBDayPhase) -> String {
        switch phase {
        case .dawn, .morning: return "Good morning"
        case .afternoon:      return "Good afternoon"
        case .evening, .night: return "Good evening"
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
                            Text(s.label)
                                .foregroundStyle(CBColors.fg)
                        }
                        .font(.cb(size: 13, weight: .medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.cbPress(scale: 0.965, pressedOpacity: 0.86))
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 4)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.destructive)
            Text(message)
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.destructive)
                .lineLimit(2)
            Spacer()
            Button("Retry") { session.retry() }
                .font(.cb(size: 12, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(CBColors.accent, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(CBColors.record.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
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
                                    .font(.cb(size: 11, weight: .medium))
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
                        .padding(.top, 20)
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
                    .font(.cb(size: 20, weight: .bold))
                    .foregroundStyle(CBColors.fg)
                Text("\(messages.count) message\(messages.count == 1 ? "" : "s")")
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.cb(size: 13, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                    .frame(width: 32, height: 32)
                    .background(CBColors.fg.opacity(0.08), in: Circle())
            }
            .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(CBColors.bg)
    }

    private var emptyHistory: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock")
                .font(.cb(size: 28))
                .foregroundStyle(CBColors.muted)
            Text("No conversation history")
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text("Messages from this chat will appear here.")
                .font(.cb(size: 12))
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
                    .font(.cb(size: 12, weight: .semibold))
                    .foregroundStyle(message.role == .user ? CBColors.accent : CBColors.mutedStrong)
                Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.cb(size: 11))
                    .foregroundStyle(CBColors.muted)
                if message.isStreaming {
                    Text("Streaming")
                        .font(.cb(size: 10, weight: .medium))
                        .foregroundStyle(CBColors.warning)
                }
            }
            Text(message.text.isEmpty ? "No content yet." : message.text)
                .font(.cb(size: 13.5))
                .foregroundStyle(CBColors.fgSoft)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(CBColors.fg.opacity(0.045))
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
