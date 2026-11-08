import DesignSystem
import SwiftUI

/// Activity › Inbox from desktop: what Collabute did or noticed, newest first.
/// Tap opens the meeting (or link) it's about and marks it read.
public struct InboxScreen: View {
    @Bindable var store: InboxStore
    let onOpen: (TapTarget) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(store: InboxStore, onOpen: @escaping (TapTarget) -> Void) {
        self.store = store
        self.onOpen = onOpen
    }

    public var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $store.unreadOnly) {
                    Text("All").tag(false)
                    Text("Unread").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

                if store.items.isEmpty, !store.isLoading {
                    Text(store.error ?? (store.unreadOnly ? "Nothing unread." : "Nothing here yet."))
                        .font(.cb(size: 14))
                        .foregroundStyle(CBColors.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, CBSpacing.xxl)
                        .listRowBackground(Color.clear)
                }
                ForEach(store.items) { item in
                    Button {
                        Task { await store.markRead(item) }
                        if let target = Self.target(for: item) {
                            dismiss()
                            onOpen(target)
                        }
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
                                Label("Read", systemImage: "envelope.open")
                            }
                            .tint(CBColors.accent)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CBColors.bg)
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if store.unreadCount > 0 {
                        Button("Mark all read") { Task { await store.markAllRead() } }
                            .font(.cb(size: 14, weight: .medium))
                            .foregroundStyle(CBColors.accent)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                }
            }
            .refreshable { await store.load() }
            .task { await store.load() }
            .onChange(of: store.unreadOnly) { _, _ in Task { await store.load() } }
        }
    }

    private func row(_ item: InboxNotification) -> some View {
        HStack(alignment: .top, spacing: CBSpacing.m) {
            Circle()
                .fill(item.read ? Color.clear : CBColors.accent)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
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
    }

    /// Where a notification leads: its meeting, or an https link.
    static func target(for item: InboxNotification) -> TapTarget? {
        if item.sourceType == "MEETING", let id = item.sourceId { return .meeting(id: id) }
        if let raw = item.actionUrl, let url = URL(string: raw), url.scheme == "https" { return .url(url) }
        return nil
    }
}
