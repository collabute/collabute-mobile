import DesignSystem
import Realtime
import Routines
import SwiftUI
import UserNotifications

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
    /// The notification prompt is asked for here, where notifications live,
    /// instead of at sign-in.
    @State private var offerNotifications = false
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
                if section == .inbox, offerNotifications {
                    notificationsOffer
                }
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
            .task {
                offerNotifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
            }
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

    private var notificationsOffer: some View {
        HStack(spacing: CBSpacing.s) {
            Image(systemName: "bell.badge")
                .foregroundStyle(CBColors.accent)
                .accessibilityHidden(true)
            Text("Get a notification when a summary is ready or a meeting is about to start.")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.fg)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Turn On") {
                Task {
                    let center = UNUserNotificationCenter.current()
                    let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
                    // The token reaches the gateway through the app delegate.
                    #if !targetEnvironment(simulator)
                    if granted { UIApplication.shared.registerForRemoteNotifications() }
                    #endif
                    offerNotifications = false
                }
            }
            .font(.cb(size: 13, weight: .semibold))
            .foregroundStyle(CBColors.accent)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, CBSpacing.m)
        .background(CBColors.cardElev, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
        .padding(.horizontal, CBSpacing.page)
        .padding(.bottom, CBSpacing.s)
    }
}
