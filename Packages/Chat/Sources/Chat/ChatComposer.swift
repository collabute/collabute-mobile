import DesignSystem
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The message box: text, attachments (images and PDFs, 5 files of 10 MB
/// at most, as on desktop), @mentions of integrations, send / stop.
public struct ChatComposer: View {
    @Bindable var conversation: ChatConversation
    let placeholder: String
    var allowsAttachments = true
    var allowsMentions = true
    /// With the box empty, the send button talks to Obvee instead.
    var onVoice: (() -> Void)?

    @State private var text = ""
    @State private var attachments: [ChatAttachment] = []
    @State private var mentions: [String] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showPhotos = false
    @State private var notice: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    static let mentionable: [(id: String, label: String)] = [
        ("google_calendar", "Google Calendar"), ("linear", "Linear"),
        ("slack", "Slack"), ("notion", "Notion"), ("github", "GitHub"), ("vercel", "Vercel"), ("posthog", "PostHog"),
    ]
    private static let maxFiles = 5
    private static let maxBytes = 10 * 1024 * 1024

    public init(
        conversation: ChatConversation,
        placeholder: String,
        allowsAttachments: Bool = true,
        allowsMentions: Bool = true,
        onVoice: (() -> Void)? = nil
    ) {
        self.conversation = conversation
        self.placeholder = placeholder
        self.allowsAttachments = allowsAttachments
        self.allowsMentions = allowsMentions
        self.onVoice = onVoice
    }

    public var body: some View {
        let maxLines = typeSize.isAccessibilitySize || verticalSizeClass == .compact ? 2 : 6
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            if !attachments.isEmpty || !mentions.isEmpty { chips }
            if let notice {
                Text(notice).font(.cb(size: 12)).foregroundStyle(CBColors.warning)
            }
            HStack(alignment: .bottom, spacing: CBSpacing.xs) {
                if allowsAttachments || allowsMentions { plusMenu }
                TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(CBColors.mutedStrong), axis: .vertical)
                    .font(CBTypography.body)
                    .foregroundStyle(CBColors.fg)
                    .lineLimit(1...maxLines)
                    .padding(.vertical, CBSpacing.s)
                    .frame(minHeight: 44)
                sendButton
            }
            .padding(CBSpacing.xs)
            .glassEffect(.regular.tint(CBColors.card.opacity(0.6)), in: .rect(cornerRadius: 26))
        }
        .padding(.horizontal, CBSpacing.page)
        .padding(.bottom, CBSpacing.s)
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: Self.maxFiles, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for (index, item) in items.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self) else {
                        notice = "Couldn't read that photo."
                        continue
                    }
                    guard let jpeg = await Self.jpeg(from: data) else {
                        notice = "That photo isn't in a format Collabute can send."
                        continue
                    }
                    add(ChatAttachment(filename: items.count > 1 ? "Photo \(index + 1).jpg" : "Photo.jpg", mediaType: "image/jpeg", data: jpeg))
                }
                photoItems = []
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .png, .jpeg, .plainText], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size <= Self.maxBytes else { notice = "\(url.lastPathComponent) is over 10 MB."; continue }
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                    notice = "Couldn't read \(url.lastPathComponent)."
                    continue
                }
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                add(ChatAttachment(filename: url.lastPathComponent, mediaType: type, data: data))
            }
        }
    }

    /// Library photos are usually HEIC: send what the name and type say, a
    /// JPEG, no larger than 2048 px on its long side.
    nonisolated static func jpeg(from data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { return nil }
            let longSide = max(image.size.width, image.size.height) * image.scale
            guard longSide > 2048 else { return image.jpegData(compressionQuality: 0.85) }
            let factor = 2048 / longSide
            let target = CGSize(width: image.size.width * image.scale * factor, height: image.size.height * image.scale * factor)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: target))
            }
            return resized.jpegData(compressionQuality: 0.85)
        }.value
    }

    private var plusMenu: some View {
        Menu {
            if allowsAttachments {
                Button { showPhotos = true } label: { Label("Photos", systemImage: "photo") }
                Button { showFiles = true } label: { Label("Files", systemImage: "doc") }
            }
            if allowsMentions {
                Menu {
                    ForEach(Self.mentionable, id: \.id) { item in
                        Button(item.label) { if !mentions.contains(item.id) { mentions.append(item.id) } }
                    }
                } label: { Label("Mention an integration", systemImage: "at") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .frame(width: 34, height: 34)
                .background(CBColors.secondary, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Add")
        .accessibilityHint(allowsAttachments ? "Attach photos or files, or mention an integration" : "Mention an integration")
    }

    private var voiceMode: Bool { onVoice != nil && !canSend && !conversation.isStreaming }

    private var sendButton: some View {
        Button {
            if voiceMode {
                onVoice?()
            } else if conversation.isStreaming {
                conversation.stop()
            } else {
                conversation.send(text, attachments: attachments, mentions: mentions)
                text = ""
                attachments = []
                mentions = []
                notice = nil
            }
        } label: {
            Image(systemName: voiceMode ? "waveform" : conversation.isStreaming ? "stop.fill" : "arrow.up")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(voiceMode ? CBColors.onAccent : CBColors.bg)
                .frame(width: 34, height: 34)
                .background(voiceMode ? CBColors.accent : canSend || conversation.isStreaming ? CBColors.fg : CBColors.muted.opacity(0.5), in: Circle())
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!voiceMode && !canSend && !conversation.isStreaming)
        .accessibilityLabel(voiceMode ? "Talk to Obvee" : conversation.isStreaming ? "Stop" : "Send")
    }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CBSpacing.s) {
                ForEach(mentions, id: \.self) { id in
                    chip("@" + (Self.mentionable.first { $0.id == id }?.label ?? id)) { mentions.removeAll { $0 == id } }
                }
                ForEach(attachments) { file in
                    chip(file.filename) { attachments.removeAll { $0.id == file.id } }
                }
            }
            .padding(.horizontal, CBSpacing.xs)
        }
    }

    private func chip(_ label: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Text(label).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(label)")
        }
        .font(.cb(size: 12, weight: .medium))
        .foregroundStyle(CBColors.fgSoft)
        .padding(.leading, CBSpacing.l)
        .background(CBColors.secondary, in: Capsule())
    }

    private func add(_ file: ChatAttachment) {
        guard attachments.count < Self.maxFiles else { notice = "Up to \(Self.maxFiles) files."; return }
        guard file.data.count <= Self.maxBytes else { notice = "\(file.filename) is over 10 MB."; return }
        // Text files go in as text, like desktop.
        if file.mediaType.hasPrefix("text/"), let string = String(data: file.data, encoding: .utf8) {
            text += (text.isEmpty ? "" : "\n\n") + string
            return
        }
        attachments.append(file)
    }
}
