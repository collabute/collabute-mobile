import DesignSystem
import Realtime
import Routines
import SwiftUI

/// Desktop's Activity: the inbox and your routines.
struct ActivityScreen: View {
    enum Section: String, CaseIterable, Identifiable {
        case inbox = "Inbox"
        case jobs = "Jobs"
        case routines = "Routines"
        var id: String { rawValue }
    }

    @Bindable var inbox: InboxStore
    @Bindable var routines: RoutinesStore
    @Bindable var jobs: JobsStore
    let onOpen: (TapTarget) -> Void
    let onOpenJob: (AgentJob) -> Void
    @State var section: Section = .inbox
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Activity", selection: $section) {
                    ForEach(Section.allCases) { item in
                        if item == .jobs, jobs.needingYou > 0 {
                            Text("\(item.rawValue) (\(jobs.needingYou))").tag(item)
                        } else {
                            Text(item.rawValue).tag(item)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, CBSpacing.page)
                .padding(.vertical, CBSpacing.s)
                switch section {
                case .inbox:
                    InboxList(store: inbox) { target in
                        dismiss()
                        onOpen(target)
                    }
                case .jobs:
                    JobsList(store: jobs) { job in
                        dismiss()
                        onOpenJob(job)
                    }
                case .routines:
                    RoutinesView(store: routines)
                }
            }
            .background(CBColors.bg)
            #if DEBUG
            .onAppear {
                switch ProcessInfo.processInfo.environment["CB_DEV_ACTIVITY"] {
                case "routines": section = .routines
                case "jobs": section = .jobs
                default: break
                }
            }
            #endif
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if section == .inbox, inbox.unreadCount > 0 {
                        Button("Mark All Read") { Task { await inbox.markAllRead() } }
                            .font(.cb(size: 14, weight: .medium))
                            .foregroundStyle(CBColors.accent)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                }
            }
        }
    }
}
