import DesignSystem
import SwiftUI

/// Activity › Inbox from desktop: what Collabute did or noticed, newest first.
/// Tap opens the meeting (or link) it's about and marks it read. Shown inside
/// the app's Activity screen.
public struct InboxList: View {
    @Bindable var store: InboxStore
    let onOpen: (TapTarget) -> Void

    public init(store: InboxStore, onOpen: @escaping (TapTarget) -> Void) {
        self.store = store
        self.onOpen = onOpen
    }

    public var body: some View {
        List {
            Picker("Show", selection: $store.unreadOnly) {
                Text("All").tag(false)
                Text("Unread").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

            if store.items.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CBSpacing.xxl)
                    .listRowBackground(Color.clear)
            }
            ForEach(store.items) { item in
                Button {
                    open(item)
                } label: {
                    row(item)
                }
                .listRowBackground(CBColors.card)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { Task { await store.delete(item) } } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    if !item.read {
                        Button { Task { await store.markRead(item) } } label: {
                            Label("Mark as read", systemImage: "envelope.open")
                        }
                        .tint(CBColors.accent)
                    }
                }
                .contextMenu {
                    if !item.read {
                        Button { Task { await store.markRead(item) } } label: {
                            Label("Mark as read", systemImage: "envelope.open")
                        }
                    }
                    Button(role: .destructive) { Task { await store.delete(item) } } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await store.load() }
        .task { await store.load() }
        .onChange(of: store.unreadOnly) { _, _ in Task { await store.load() } }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.isLoading {
            ProgressView().tint(CBColors.muted)
                .accessibilityLabel("Loading inbox")
        } else if let error = store.error {
            VStack(spacing: CBSpacing.s) {
                Text("Couldn't load your inbox. \(error)")
                    .font(.cb(size: 14))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await store.load() } }
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(minHeight: 44)
                    .buttonStyle(.borderless)
            }
        } else {
            Text(store.unreadOnly ? "Nothing unread." : "Nothing here yet.")
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.muted)
        }
    }

    private func open(_ item: InboxNotification) {
        Task { await store.markRead(item) }
        if let target = Self.target(for: item) { onOpen(target) }
    }

    private func row(_ item: InboxNotification) -> some View {
        HStack(alignment: .top, spacing: CBSpacing.m) {
            Circle()
                .fill(item.read ? Color.clear : CBColors.accent)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.cb(size: 14, weight: item.read ? .regular : .semibold))
                    .foregroundStyle(CBColors.fg)
                    .multilineTextAlignment(.leading)
                if let description = item.description, !description.isEmpty {
                    Text(description)
                        .font(.cb(size: 13))
                        .foregroundStyle(CBColors.muted)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                Text(item.createdAt, format: .relative(presentation: .named))
                    .font(.cbMono(size: 11))
                    .foregroundStyle(CBColors.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, CBSpacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.read ? "" : "Unread")
        .accessibilityHint(Self.target(for: item) == nil ? "" : "Opens it")
    }

    /// Where a notification leads: its meeting, or an https link.
    static func target(for item: InboxNotification) -> TapTarget? {
        if item.sourceType == "MEETING", let id = item.sourceId { return .meeting(id: id) }
        if let raw = item.actionUrl, let url = URL(string: raw), url.scheme == "https" { return .url(url) }
        return nil
    }
}
