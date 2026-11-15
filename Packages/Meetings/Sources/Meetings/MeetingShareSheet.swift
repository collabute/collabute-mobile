import DesignSystem
import Networking
import SwiftUI
import UIKit

/// Share a meeting the way desktop does: a link (private to the workspace or
/// public), the system share sheet (Mail, Slack, Messages…), and sharing with
/// teammates inside Collabute. Only the link is handed to other apps; the
/// notes stay behind it, readable by whoever the link allows.
struct MeetingShareSheet: View {
    let meetingId: String
    let title: String
    let api: MeetingsAPI
    @Environment(\.dismiss) private var dismiss

    @State private var link: MeetingShareLink?
    @State private var isPublic = false
    @State private var shares: [MeetingInternalShare] = []
    @State private var emails = ""
    @State private var working = false
    @State private var message: String?
    @State private var copied = false
    @State private var activityURL: ActivityURL?
    @State private var confirmTurnOff = false
    @State private var pendingRevoke: MeetingInternalShare?

    /// The link for the mode picked above, if one exists.
    private var currentLink: MeetingShareLink? {
        guard let link, link.accessMode == (isPublic ? "public" : "private") else { return nil }
        return link
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CBSpacing.xl) {
                    linkSection
                    teamSection
                    if let message {
                        Text(message).font(.cb(size: 13)).foregroundStyle(CBColors.destructive)
                    }
                }
                .padding(CBSpacing.page)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(CBColors.bg.ignoresSafeArea())
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }.font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
                }
            }
            .task { await load() }
            .sheet(item: $activityURL) { item in
                ActivityView(url: item.url, subject: title)
                    .presentationDetents([.medium, .large])
            }
            .confirmationDialog("Turn off this link?", isPresented: $confirmTurnOff, titleVisibility: .visible) {
                Button("Turn Off Link", role: .destructive) { Task { await turnOffLink() } }
            } message: {
                Text("Anyone who has it can no longer open the notes.")
            }
            .confirmationDialog(
                "Remove access?",
                isPresented: Binding(get: { pendingRevoke != nil }, set: { if !$0 { pendingRevoke = nil } }),
                titleVisibility: .visible,
                presenting: pendingRevoke
            ) { share in
                Button("Remove", role: .destructive) { Task { await revoke(share) } }
            } message: { share in
                Text("\(share.label) can no longer open this meeting in Collabute.")
            }
            .onChange(of: message) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
        }
    }

    // MARK: - Link

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("Link")
            Picker("Who can open it", selection: $isPublic) {
                Text("Workspace").tag(false)
                Text("Anyone with the link").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: isPublic) { _, _ in copied = false }
            Text(linkCaption)
                .font(.cb(size: 12)).foregroundStyle(CBColors.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: CBSpacing.s) {
                Button {
                    Task {
                        await withLink { url in
                            UIPasteboard.general.url = url
                            copied = true
                            AccessibilityNotification.Announcement("Link copied").post()
                        }
                    }
                } label: {
                    Label(copied ? "Copied" : (currentLink == nil ? "Create and copy link" : "Copy link"), systemImage: copied ? "checkmark" : "link")
                        .font(.cb(size: 14, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(CBColors.fg, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                }
                Button {
                    Task { await withLink { url in activityURL = ActivityURL(url: url) } }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.cb(size: 15, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .frame(width: 48, height: 44)
                        .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                }
                .accessibilityLabel("Share link")
            }
            .disabled(working)

            if currentLink != nil {
                Button(role: .destructive) { confirmTurnOff = true } label: {
                    Text("Turn off link")
                        .font(.cb(size: 13, weight: .medium))
                        .foregroundStyle(CBColors.destructive)
                        .frame(minHeight: 44)
                }
                .disabled(working)
            }
        }
    }

    private var linkCaption: String {
        let who = isPublic ? "Anyone with the link can read the notes" : "People in your workspace can open it"
        if let currentLink, let expires = Self.parseDate(currentLink.expiresAt) {
            return "\(who) until \(expires.formatted(date: .abbreviated, time: .omitted))."
        }
        return isPublic ? "\(who) for 7 days." : "\(who) for 30 days."
    }

    // MARK: - Team

    private var teamSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("In Collabute")
            Button {
                Task { await run { shares = try await api.shareWithWorkspace(meetingId: meetingId) } }
            } label: {
                Label(
                    shares.contains { $0.scope == "organization" } ? "Shared with everyone in the workspace" : "Share with everyone in the workspace",
                    systemImage: "person.3"
                )
                .font(.cb(size: 14, weight: .medium))
                .foregroundStyle(CBColors.fg)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, CBSpacing.l)
                .padding(.vertical, CBSpacing.s)
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
            .disabled(working || shares.contains { $0.scope == "organization" })

            HStack(spacing: CBSpacing.s) {
                TextField("name@company.com, …", text: $emails)
                    .font(CBTypography.body)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(shareWithEmails)
                    .padding(CBSpacing.m)
                    .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    .accessibilityLabel("Email addresses")
                Button("Share", action: shareWithEmails)
                    .font(.cb(size: 14, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(working || emails.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !shares.isEmpty {
                VStack(spacing: 0) {
                    ForEach(shares) { share in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(share.label).font(.cb(size: 14)).foregroundStyle(CBColors.fg)
                                Text("Shared by \(share.sharedBy.label)").font(.cb(size: 12)).foregroundStyle(CBColors.muted)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            if share.canRevoke {
                                Button("Remove") { pendingRevoke = share }
                                    .font(.cb(size: 13, weight: .medium))
                                    .foregroundStyle(CBColors.destructive)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .accessibilityLabel("Remove \(share.label)")
                            }
                        }
                        .padding(.vertical, CBSpacing.xs)
                        .padding(.horizontal, CBSpacing.l)
                    }
                }
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
        }
    }

    // MARK: - Helpers

    private func shareWithEmails() {
        let parts = emails.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        let valid = parts.filter(Self.isEmail)
        guard !parts.isEmpty else { return }
        guard valid.count == parts.count else {
            message = "Check the email addresses: \(parts.filter { !Self.isEmail($0) }.joined(separator: ", "))"
            return
        }
        Task { await run { shares = try await api.share(meetingId: meetingId, withEmails: Array(valid.prefix(50))); emails = "" } }
    }

    static func isEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix(".") else { return false }
        return !value.contains(where: \.isWhitespace)
    }

    private func load() async {
        if let existing = await api.shareLink(meetingId: meetingId) {
            link = existing
            isPublic = existing.accessMode == "public"
        }
        shares = (try? await api.internalShares(meetingId: meetingId)) ?? []
    }

    private func withLink(_ use: (URL) -> Void) async {
        if let currentLink, let url = URL(string: currentLink.shareUrl) {
            use(url)
            return
        }
        await run {
            let created = try await api.createShareLink(meetingId: meetingId, isPublic: isPublic)
            link = created
            if let url = URL(string: created.shareUrl) { use(url) }
        }
    }

    private func turnOffLink() async {
        await run {
            try await api.deleteShareLink(meetingId: meetingId)
            link = nil
            copied = false
        }
    }

    private func revoke(_ share: MeetingInternalShare) async {
        await run {
            try await api.revoke(share, meetingId: meetingId)
            shares = try await api.internalShares(meetingId: meetingId)
        }
    }

    private func run(_ work: () async throws -> Void) async {
        working = true
        message = nil
        defer { working = false }
        do { try await work() } catch { message = UserFacingError.message(for: error) }
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? fractional.parse(value)) ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ActivityURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// The system share sheet for a link, presented right after the link is
/// made so one tap shares it.
private struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    let subject: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [SubjectItem(url: url, subject: subject)], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private final class SubjectItem: NSObject, UIActivityItemSource {
        let url: URL
        let subject: String

        init(url: URL, subject: String) {
            self.url = url
            self.subject = subject
        }

        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }
        func activityViewController(_ controller: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { url }
        func activityViewController(_ controller: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String { subject }
    }
}
