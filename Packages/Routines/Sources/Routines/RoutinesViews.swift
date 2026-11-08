import DesignSystem
import SwiftUI

/// Your routines and the gallery to add more. Lives in Activity, as on desktop.
public struct RoutinesView: View {
    @Bindable var store: RoutinesStore

    public init(store: RoutinesStore) {
        self.store = store
    }

    public var body: some View {
        List {
            if !store.active.isEmpty {
                Section {
                    ForEach(store.active) { schedule in
                        NavigationLink {
                            RoutineDetailView(store: store, schedule: schedule)
                        } label: {
                            routineRow(schedule)
                        }
                        .listRowBackground(CBColors.card)
                    }
                } header: {
                    sectionHeader("Your routines")
                }
            }
            ForEach(RoutineTemplate.Category.allCases, id: \.self) { category in
                let templates = RoutineTemplate.all.filter { $0.category == category }
                Section {
                    ForEach(templates) { template in
                        templateRow(template)
                            .listRowBackground(CBColors.card)
                    }
                } header: {
                    sectionHeader(category.label)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await store.load() }
        .task { await store.load() }
        .overlay(alignment: .bottom) { notice }
    }

    private func routineRow(_ schedule: Schedule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(schedule.name).font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
                if schedule.isPaused {
                    Text("Paused").font(.cb(size: 11, weight: .medium)).foregroundStyle(CBColors.warning)
                }
            }
            Text(schedule.scheduleSpec.label).font(.cb(size: 12)).foregroundStyle(CBColors.mutedStrong)
            if let next = schedule.nextRunAt, !schedule.isPaused {
                Text("Next: \(next.formatted(.relative(presentation: .named)))")
                    .font(.cbMono(size: 11)).foregroundStyle(CBColors.muted)
            }
        }
        .padding(.vertical, 2)
    }

    private func templateRow(_ template: RoutineTemplate) -> some View {
        HStack(alignment: .top, spacing: CBSpacing.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text(template.name).font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
                Text(template.summary).font(.cb(size: 13)).foregroundStyle(CBColors.muted).fixedSize(horizontal: false, vertical: true)
                Text(template.spec.build().label).font(.cbMono(size: 11)).foregroundStyle(CBColors.mutedStrong)
            }
            Spacer(minLength: CBSpacing.s)
            if store.isAdded(template) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(CBColors.success)
                    .accessibilityLabel("Added")
            } else {
                Button("Add") { Task { await store.add(template) } }
                    .font(.cb(size: 13, weight: .semibold))
                    .foregroundStyle(CBColors.bg)
                    .padding(.horizontal, CBSpacing.m)
                    .padding(.vertical, 6)
                    .background(CBColors.fg, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased()).font(CBTypography.caption).tracking(0.6).foregroundStyle(CBColors.mutedStrong)
    }

    @ViewBuilder
    private var notice: some View {
        if let message = store.message {
            Text(message)
                .font(.cb(size: 13, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .padding(.horizontal, CBSpacing.l)
                .padding(.vertical, CBSpacing.m)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, CBSpacing.l)
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(3))
                    store.message = nil
                }
        }
    }
}

/// A routine: what it does, when, its runs and their reports.
struct RoutineDetailView: View {
    @Bindable var store: RoutinesStore
    let schedule: Schedule
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var showPrompt = false

    private var current: Schedule { store.schedules.first { $0.id == schedule.id } ?? schedule }

    var body: some View {
        List {
            Section {
                LabeledContent("When", value: current.scheduleSpec.label)
                if let next = current.nextRunAt, !current.isPaused {
                    LabeledContent("Next run", value: next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                }
                LabeledContent("Delivers to", value: "Inbox")
                Toggle("Paused", isOn: Binding(
                    get: { current.isPaused },
                    set: { paused in Task { await store.setPaused(current, paused: paused) } }
                ))
                .tint(CBColors.accent)
            }
            .listRowBackground(CBColors.card)

            Section {
                Button {
                    Task { await store.runNow(current) }
                } label: {
                    Label("Run now", systemImage: "play.fill").foregroundStyle(CBColors.fg)
                }
                DisclosureGroup("What it does", isExpanded: $showPrompt) {
                    Text(current.prompt).font(.cb(size: 13)).foregroundStyle(CBColors.mutedStrong)
                }
                .tint(CBColors.fg)
            }
            .listRowBackground(CBColors.card)

            Section {
                let runs = store.runs[current.id] ?? []
                if runs.isEmpty {
                    Text("No runs yet.").font(.cb(size: 13)).foregroundStyle(CBColors.muted)
                }
                ForEach(runs) { run in
                    VStack(alignment: .leading, spacing: CBSpacing.s) {
                        HStack {
                            Text((run.completedAt ?? run.startedAt ?? run.scheduledFor ?? .now).formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                .font(.cbMono(size: 12)).foregroundStyle(CBColors.mutedStrong)
                            Spacer()
                            Text(run.status.capitalized).font(.cb(size: 11, weight: .semibold)).foregroundStyle(color(for: run.status))
                        }
                        if let report = run.output?.report, !report.isEmpty {
                            CBMarkdown(report, font: .cb(size: 13))
                        } else if let error = run.error {
                            Text(error).font(.cb(size: 12)).foregroundStyle(CBColors.destructive)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("RUNS").font(CBTypography.caption).tracking(0.6).foregroundStyle(CBColors.mutedStrong)
            }
            .listRowBackground(CBColors.card)

            Section {
                Button("Delete routine", role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(CBColors.card)
        }
        .scrollContentBackground(.hidden)
        .background(CBColors.bg)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadRuns(current) }
        .refreshable { await store.loadRuns(current) }
        .confirmationDialog("Delete \(current.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    await store.delete(current)
                    dismiss()
                }
            }
        }
    }

    private func color(for status: String) -> Color {
        switch status {
        case "completed": return CBColors.success
        case "failed": return CBColors.destructive
        case "running", "pending": return CBColors.accent
        default: return CBColors.warning
        }
    }
}
