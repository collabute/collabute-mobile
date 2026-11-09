import DesignSystem
import SwiftUI

/// Home: talk to Collabute across every meeting and connected tool. An empty
/// conversation sits on the field with a greeting, like desktop Home.
public struct ChatHomeScreen: View {
    @Bindable var conversation: ChatConversation
    var onConnect: ((String) -> Void)?
    var today: AnyView?
    var inboxBadge: Int = 0
    var onInboxTap: (() -> Void)?
    var onObveeTap: (() -> Void)?
    @State private var showHistory = false

    private static let starters = [
        "What did we decide this week?",
        "Prep me for my next meeting",
        "Summarize my last meeting",
    ]

    public init(
        conversation: ChatConversation,
        onConnect: ((String) -> Void)? = nil,
        today: AnyView? = nil,
        inboxBadge: Int = 0,
        onInboxTap: (() -> Void)? = nil,
        onObveeTap: (() -> Void)? = nil
    ) {
        self.conversation = conversation
        self.onConnect = onConnect
        self.today = today
        self.inboxBadge = inboxBadge
        self.onInboxTap = onInboxTap
        self.onObveeTap = onObveeTap
    }

    public var body: some View {
        let phase = CBDayPhase.current()
        let onField = conversation.messages.isEmpty && !conversation.isLoadingHistory
        VStack(spacing: 0) {
            header(phase: phase, onField: onField)
            if onField {
                // Nothing said yet: Today and the starters sit just above the
                // message box, not in the middle of the page.
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    starters
                }
                .padding(.horizontal, CBSpacing.page)
                .padding(.bottom, CBSpacing.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                ChatThreadView(conversation: conversation, onConnect: onConnect)
            }
            ChatComposer(conversation: conversation, placeholder: "Ask Collabute…", onVoice: onObveeTap)
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                CBColors.bg
                if onField {
                    CBLandscape(phase: phase).frame(height: 520).transition(.opacity)
                }
            }
            .ignoresSafeArea()
            .animation(CBMotion.fast, value: onField)
        }
        .sheet(isPresented: $showHistory) {
            ChatHistorySheet(conversation: conversation)
                .presentationDetents([.medium, .large])
                .presentationBackground(CBColors.bg)
        }
        .task {
            await conversation.refreshSessions()
            #if DEBUG
            // CB_DEV_CHAT_SEND="question" sends it once on launch (simulator tests).
            if let text = ProcessInfo.processInfo.environment["CB_DEV_CHAT_SEND"], conversation.messages.isEmpty {
                conversation.send(text)
            }
            #endif
        }
    }

    private func header(phase: CBDayPhase, onField: Bool) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(onField ? Self.greeting(phase) : (conversation.currentTitle ?? "Collabute"))
                    .font(onField ? CBTypography.largeTitle : .cbDisplay(size: 22, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(onField ? phase.ink : CBColors.fg)
                    .lineLimit(1)
                if onField {
                    Text("Ask across every meeting and connected tool.")
                        .font(CBTypography.subhead)
                        .foregroundStyle(phase.inkMuted)
                }
            }
            Spacer()
            HStack(spacing: CBSpacing.s) {
                if let onInboxTap {
                    GlassPillButton(systemImage: "bell", badge: inboxBadge, action: onInboxTap)
                        .accessibilityLabel(inboxBadge > 0 ? "Inbox, \(inboxBadge) unread" : "Inbox")
                }
                GlassPillButton(systemImage: "clock.arrow.circlepath") { showHistory = true }
                    .accessibilityLabel("Conversations")
                if !conversation.messages.isEmpty {
                    GlassPillButton(systemImage: "square.and.pencil") { conversation.newChat() }
                        .accessibilityLabel("New chat")
                }
            }
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.top, onField ? CBSpacing.l : CBSpacing.s)
        .padding(.bottom, CBSpacing.s)
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            if let today {
                today.padding(.bottom, CBSpacing.m)
            }
            ForEach(Self.starters, id: \.self) { starter in
                Button { conversation.send(starter) } label: {
                    Text(starter)
                        .font(.cb(size: 14, weight: .medium))
                        .foregroundStyle(CBColors.fg)
                        .padding(.horizontal, CBSpacing.l)
                        .padding(.vertical, CBSpacing.m)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: CBRadius.m))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func greeting(_ phase: CBDayPhase) -> String {
        switch phase {
        case .dawn, .morning: return "Good morning"
        case .afternoon: return "Good afternoon"
        case .evening, .night: return "Good evening"
        }
    }
}

/// Past conversations: open, rename, delete. New chat at the top.
struct ChatHistorySheet: View {
    @Bindable var conversation: ChatConversation
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: ChatSessionSummary?
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                Button {
                    conversation.newChat()
                    dismiss()
                } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                }
                .listRowBackground(CBColors.card)

                Section {
                    ForEach(conversation.sessions) { session in
                        Button {
                            Task { await conversation.open(session) }
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title ?? "Untitled").font(.cb(size: 15, weight: .medium)).foregroundStyle(CBColors.fg).lineLimit(1)
                                if let preview = session.preview {
                                    Text(preview).font(.cb(size: 12)).foregroundStyle(CBColors.muted).lineLimit(1)
                                }
                            }
                        }
                        .listRowBackground(session.id == conversation.conversationId ? CBColors.secondary : CBColors.card)
                        .swipeActions {
                            Button(role: .destructive) { Task { await conversation.delete(session) } } label: { Label("Delete", systemImage: "trash") }
                            Button { newTitle = session.title ?? ""; renaming = session } label: { Label("Rename", systemImage: "pencil") }
                                .tint(CBColors.accent)
                        }
                    }
                } header: {
                    Text("Recent").font(CBTypography.caption).foregroundStyle(CBColors.mutedStrong)
                }
            }
            .scrollContentBackground(.hidden)
            .background(CBColors.bg)
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
                }
            }
            .task { await conversation.refreshSessions() }
            .alert("Rename conversation", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Save") {
                    if let session = renaming { Task { await conversation.rename(session, to: newTitle) } }
                    renaming = nil
                }
            }
        }
    }
}

/// A meeting's chat tab.
public struct MeetingChatView: View {
    @Bindable var conversation: ChatConversation

    public init(conversation: ChatConversation) {
        self.conversation = conversation
    }

    private static let starters = ["What were the decisions?", "What do I need to follow up on?", "Draft a recap I can send"]

    public var body: some View {
        VStack(spacing: 0) {
            ChatThreadView(conversation: conversation, emptyState: AnyView(
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    Text("Ask about this meeting").font(.cb(size: 14, weight: .medium)).foregroundStyle(CBColors.mutedStrong)
                    ForEach(Self.starters, id: \.self) { starter in
                        Button { conversation.send(starter) } label: {
                            Text(starter)
                                .font(.cb(size: 13, weight: .medium))
                                .foregroundStyle(CBColors.fgSoft)
                                .padding(.horizontal, CBSpacing.m)
                                .padding(.vertical, CBSpacing.s)
                                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, CBSpacing.l)
            ))
            ChatComposer(conversation: conversation, placeholder: "Ask about this meeting…", allowsMentions: false)
        }
        .task {
            await conversation.loadMeetingHistory()
            #if DEBUG
            if let text = ProcessInfo.processInfo.environment["CB_DEV_MEETING_CHAT_SEND"], conversation.messages.isEmpty {
                conversation.send(text)
            }
            #endif
        }
    }
}
