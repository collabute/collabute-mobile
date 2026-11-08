import DesignSystem
import Networking
import SwiftUI

/// Share a meeting the way desktop does: a link (private to the workspace or
/// public), the system share sheet (Mail, Slack, Messages…), and sharing with
/// teammates inside Collabute.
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
            .background(CBColors.bg.ignoresSafeArea())
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
                }
            }
            .task { await load() }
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
            .onChange(of: isPublic) { _, _ in link = nil }
            Text(isPublic ? "Anyone with the link can read the notes for 7 days." : "People in your workspace can open it for 30 days.")
                .font(.cb(size: 12)).foregroundStyle(CBColors.muted)

            HStack(spacing: CBSpacing.s) {
                Button {
                    Task { await withLink { url in UIPasteboard.general.string = url.absoluteString; copied = true } }
                } label: {
                    Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "link")
                        .font(.cb(size: 14, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, CBSpacing.m)
                        .background(CBColors.fg, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                }
                if let url = link.flatMap({ URL(string: $0.shareUrl) }), link?.accessMode == (isPublic ? "public" : "private") {
                    ShareLink(item: url, subject: Text(title), message: Text(title)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.cb(size: 15, weight: .semibold))
                            .foregroundStyle(CBColors.fg)
                            .frame(width: 48, height: 44)
                            .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    }
                } else {
                    Button {
                        Task { await withLink { _ in } }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.cb(size: 15, weight: .semibold))
                            .foregroundStyle(CBColors.fg)
                            .frame(width: 48, height: 44)
                            .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    }
                }
            }
            .disabled(working)
        }
    }

    // MARK: - Team

    private var teamSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("In Collabute")
            Button {
                Task { await run { shares = try await api.shareWithWorkspace(meetingId: meetingId) } }
            } label: {
                Label("Share with everyone in the workspace", systemImage: "person.3")
                    .font(.cb(size: 14, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(CBSpacing.l)
                    .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
            .disabled(working || shares.contains { $0.scope == "organization" })

            HStack(spacing: CBSpacing.s) {
                TextField("name@company.com, …", text: $emails)
                    .font(CBTypography.body)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(CBSpacing.m)
                    .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                Button("Share") {
                    let list = emails.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { $0.contains("@") }
                    guard !list.isEmpty else { return }
                    Task { await run { shares = try await api.share(meetingId: meetingId, withEmails: list); emails = "" } }
                }
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.accent)
                .disabled(working)
            }

            if !shares.isEmpty {
                VStack(spacing: 0) {
                    ForEach(shares) { share in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(share.label).font(.cb(size: 14)).foregroundStyle(CBColors.fg)
                                Text("Shared by \(share.sharedBy.label)").font(.cb(size: 12)).foregroundStyle(CBColors.muted)
                            }
                            Spacer()
                            if share.canRevoke {
                                Button("Remove") {
                                    Task { await run { try await api.revoke(share, meetingId: meetingId); shares = try await api.internalShares(meetingId: meetingId) } }
                                }
                                .font(.cb(size: 13, weight: .medium))
                                .foregroundStyle(CBColors.destructive)
                            }
                        }
                        .padding(.vertical, CBSpacing.m)
                        .padding(.horizontal, CBSpacing.l)
                    }
                }
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            }
        }
    }

    // MARK: - Helpers

    private func load() async {
        link = await api.shareLink(meetingId: meetingId)
        if let link { isPublic = link.accessMode == "public" }
        shares = (try? await api.internalShares(meetingId: meetingId)) ?? []
    }

    private func withLink(_ use: (URL) -> Void) async {
        if let link, link.accessMode == (isPublic ? "public" : "private"), let url = URL(string: link.shareUrl) {
            use(url)
            return
        }
        await run {
            let created = try await api.createShareLink(meetingId: meetingId, isPublic: isPublic)
            link = created
            if let url = URL(string: created.shareUrl) { use(url) }
        }
    }

    private func run(_ work: () async throws -> Void) async {
        working = true
        message = nil
        defer { working = false }
        do { try await work() } catch { message = UserFacingError.message(for: error) }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
    }
}
