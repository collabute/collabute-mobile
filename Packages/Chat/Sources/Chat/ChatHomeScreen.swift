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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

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
                    .frame(maxWidth: CBLayout.readableWidth, maxHeight: .infinity, alignment: .bottomLeading)
                    .frame(maxWidth: .infinity)
                } else {
                    ChatThreadView(conversation: conversation, onConnect: onConnect)
                }
            }
            .contentShape(Rectangle())
            .dismissesKeyboardOnTap()
            ChatNoticeBanner(conversation: conversation)
                .cbReadableWidth()
            ChatComposer(conversation: conversation, placeholder: "Ask Collabute…", onVoice: onObveeTap)
                .cbReadableWidth()
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                CBColors.bg
                if onField {
                    CBLandscape(phase: phase).frame(height: 520).transition(.opacity)
                }
            }
            .ignoresSafeArea()
            .animation(reduceMotion ? nil : CBMotion.fast, value: onField)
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
            let env = ProcessInfo.processInfo.environment
            if let text = env["CB_DEV_CHAT_SEND"], conversation.messages.isEmpty {
                conversation.send(text)
            }
            // CB_DEV_CHAT_SAMPLE=1 shows a canned thread; CB_DEV_CHAT_HISTORY=1 opens the conversations.
            if env["CB_DEV_CHAT_SAMPLE"] == "1" { conversation.loadSample() }
            if env["CB_DEV_CHAT_HISTORY"] == "1" { showHistory = true }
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
                    .lineLimit(onField ? 2 : 1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if onField {
                    Text("Ask across every meeting and connected tool.")
                        .font(CBTypography.subhead)
                        .foregroundStyle(phase.inkMuted)
                }
            }
            Spacer()
            HStack(spacing: CBSpacing.s) {
                if let onInboxTap {
                    GlassPillButton(systemImage: "bell", badge: inboxBadge, label: "Activity", action: onInboxTap)
                }
                GlassPillButton(systemImage: "clock.arrow.circlepath", label: "Conversations") { showHistory = true }
                if !conversation.messages.isEmpty {
                    GlassPillButton(systemImage: "square.and.pencil", label: "New chat") { conversation.newChat() }
                }
            }
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.top, onField ? CBSpacing.l : CBSpacing.s)
        .padding(.bottom, CBSpacing.s)
        .cbReadableWidth()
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
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, CBSpacing.l)
                        .padding(.vertical, CBSpacing.m)
                        .frame(minHeight: 44)
                        .background {
                            if reduceTransparency {
                                RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous).fill(CBColors.cardElev)
                            }
                        }
                        .glassEffect(reduceTransparency ? .identity : .regular.interactive(), in: .rect(cornerRadius: CBRadius.m))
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
    @State private var deleting: ChatSessionSummary?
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
                        .swipeActions(allowsFullSwipe: false) {
                            Button(role: .destructive) { deleting = session } label: { Label("Delete", systemImage: "trash") }
                            Button { newTitle = session.title ?? ""; renaming = session } label: { Label("Rename", systemImage: "pencil") }
                                .tint(CBColors.accent)
                        }
                        .contextMenu {
                            Button { newTitle = session.title ?? ""; renaming = session } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { deleting = session } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                } header: {
                    Text("Recent").font(CBTypography.caption).foregroundStyle(CBColors.mutedStrong)
                } footer: {
                    if conversation.sessions.isEmpty {
                        Text("Conversations you have show up here.").font(.cb(size: 13)).foregroundStyle(CBColors.muted)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CBColors.bg)
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "checkmark") { dismiss() }.font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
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
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog(
                "Delete \(deleting?.title ?? "this conversation")?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let session = deleting { Task { await conversation.delete(session) } }
                    deleting = nil
                }
            } message: {
                Text("It's removed from every device.")
            }
            .overlay(alignment: .bottom) { ChatNoticeBanner(conversation: conversation) }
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
                                .frame(minHeight: 44)
                                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, CBSpacing.l)
            ))
            ChatNoticeBanner(conversation: conversation)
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

/// A failure outside a turn (opening history, renaming, deleting), shown once
/// above the message box and read out by VoiceOver.
struct ChatNoticeBanner: View {
    @Bindable var conversation: ChatConversation

    var body: some View {
        if let notice = conversation.notice {
            HStack(alignment: .firstTextBaseline, spacing: CBSpacing.s) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(CBColors.warning)
                    .accessibilityHidden(true)
                Text(notice).font(.cb(size: 13)).foregroundStyle(CBColors.fg)
                Spacer(minLength: 0)
                Button { conversation.notice = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(CBColors.muted)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, CBSpacing.m)
            .padding(.vertical, CBSpacing.xs)
            .background(CBColors.cardElev, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
            .padding(.horizontal, CBSpacing.m)
            .padding(.bottom, CBSpacing.xs)
            .onAppear { AccessibilityNotification.Announcement(notice).post() }
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(6))
                if conversation.notice == notice { conversation.notice = nil }
            }
        }
    }
}
