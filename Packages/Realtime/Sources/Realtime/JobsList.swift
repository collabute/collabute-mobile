import DesignSystem
import SwiftUI

/// Activity › Jobs: what the agent is working on, what needs you, what's done.
public struct JobsList: View {
    @Bindable var store: JobsStore
    let onOpen: (AgentJob) -> Void

    public init(store: JobsStore, onOpen: @escaping (AgentJob) -> Void) {
        self.store = store
        self.onOpen = onOpen
    }

    public var body: some View {
        List {
            if store.jobs.isEmpty, !store.isLoading {
                Text("No jobs yet. Ask Collabute to do something in the background and it shows up here.")
                    .font(.cb(size: 14))
                    .foregroundStyle(CBColors.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CBSpacing.xxl)
                    .listRowBackground(Color.clear)
            }
            ForEach(store.jobs) { job in
                VStack(alignment: .leading, spacing: CBSpacing.s) {
                    Button { onOpen(job) } label: {
                        HStack(alignment: .top, spacing: CBSpacing.m) {
                            statusIcon(job)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(job.title).font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg)
                                    .multilineTextAlignment(.leading)
                                if let line = job.approval?.question ?? job.error ?? job.detail {
                                    Text(line).font(.cb(size: 13)).foregroundStyle(job.error != nil ? CBColors.destructive : CBColors.muted)
                                        .lineLimit(3).multilineTextAlignment(.leading)
                                }
                                if let date = job.finishedAt ?? job.createdAt {
                                    Text(date, format: .relative(presentation: .named)).font(.cbMono(size: 11)).foregroundStyle(CBColors.muted)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                    if job.needsYou || job.isActive {
                        HStack(spacing: CBSpacing.s) {
                            if job.needsYou {
                                actionButton("Approve", filled: true) { await store.act("approve", on: job) }
                                actionButton("Deny") { await store.act("deny", on: job) }
                            } else {
                                actionButton("Stop") { await store.act("cancel", on: job) }
                            }
                        }
                        .disabled(store.busy.contains(job.id))
                        .padding(.leading, 30)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(CBColors.card)
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await store.load() }
        .task {
            await store.load()
            // Running jobs move on their own; check again while this is open.
            while !Task.isCancelled, store.jobs.contains(where: \.isActive) {
                try? await Task.sleep(for: .seconds(5))
                await store.load()
            }
        }
    }

    private func statusIcon(_ job: AgentJob) -> some View {
        let (symbol, color): (String, Color) = switch job.status {
        case "needs_you": ("hand.raised.fill", CBColors.warning)
        case "running", "queued": ("circle.dotted", CBColors.accent)
        case "done": ("checkmark.circle.fill", CBColors.success)
        case "failed": ("exclamationmark.circle.fill", CBColors.destructive)
        default: ("minus.circle", CBColors.muted)
        }
        return Image(systemName: symbol).font(.cb(size: 16)).foregroundStyle(color).frame(width: 20).padding(.top, 1)
    }

    private func actionButton(_ title: String, filled: Bool = false, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(title)
                .font(.cb(size: 13, weight: .semibold))
                .foregroundStyle(filled ? CBColors.bg : CBColors.fg)
                .padding(.horizontal, CBSpacing.m)
                .padding(.vertical, 6)
                .background(filled ? CBColors.fg : CBColors.secondary, in: Capsule())
        }
        .buttonStyle(.borderless)
    }
}
