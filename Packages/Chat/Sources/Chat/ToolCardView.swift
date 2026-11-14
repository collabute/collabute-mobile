import DesignSystem
import SwiftUI

/// A tool call's card, by result type, like desktop's artifact registry:
/// work in progress, approval cards (confirm-action), "which one did you
/// mean?", connect prompts, generated files, errors, and a compact list for
/// information results. Cards with nothing to add beyond the answer hide.
struct ToolCardView: View {
    let card: ChatToolCard
    let messageId: String
    let conversation: ChatConversation
    let onConnect: ((String) -> Void)?
    @Environment(\.openURL) private var openURL
    @State private var openingFile = false

    /// Internal steps desktop doesn't show as cards either.
    static let quietTools: Set<String> = ["search_tools", "load_tools", "tool_search", "fetchWorkspaceContext", "workspace_context"]

    var body: some View {
        if Self.quietTools.contains(card.name) || Self.quietTools.contains(card.type) {
            EmptyView()
        } else if card.isLoading {
            working
        } else if card.type == "tool_error" {
            Label(ChatToolLabels.label(for: card.name, state: .error), systemImage: "exclamationmark.triangle")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.warning)
        } else if let error = card.error, !card.needsConfirmation {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.cb(size: 13))
                .foregroundStyle(CBColors.warning)
        } else if card.needsConfirmation || card.confirmation != .none {
            approval
        } else if card.type == "disambiguation_prompt" {
            disambiguation
        } else if card.type == "connect_prompt" {
            connect
        } else if card.artifactId != nil || card.type == "generated_file" {
            file
        } else if let items = listItems, !items.isEmpty {
            list(items)
        }
    }

    // MARK: - Working

    private var working: some View {
        HStack(spacing: CBSpacing.s) {
            ProgressView().controlSize(.mini).tint(CBColors.accent)
            Image(systemName: ChatToolLabels.symbol(for: card.name))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(CBColors.accent)
                .accessibilityHidden(true)
            if let title = card.artifactTitle {
                Text("Making \(title)…")
            } else {
                Text(ChatToolLabels.label(for: card.name) + "…")
            }
        }
        .font(.cb(size: 13))
        .foregroundStyle(CBColors.muted)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Approval

    private var payload: [String: JSONValue] {
        let keys = ["event", "schedule", "email", "task", "page", "message", "action", "booking", "preview", "draft"]
        for key in keys { if let object = card.result?[key]?.object { return object } }
        var flat = card.result?.object ?? [:]
        for skip in ["type", "pendingId", "requiresConfirmation", "action", "provider"] { flat.removeValue(forKey: skip) }
        return flat
    }

    private var approvalTitle: String {
        for key in ["title", "name", "subject", "summary"] {
            if let value = payload[key]?.string, !value.isEmpty { return value }
        }
        return Self.humanize(card.type.replacingOccurrences(of: "_preview", with: ""))
    }

    private var detailRows: [(String, String)] {
        let order = ["to", "recipients", "attendees", "channel", "startTime", "endTime", "runAt", "rrule", "location", "assignee", "dueDate", "calendarName", "project", "team"]
        var rows: [(String, String)] = []
        for key in order {
            guard let value = payload[key] else { continue }
            let text = value.array.map { $0.compactMap(\.string).joined(separator: ", ") } ?? value.string
            if let text, !text.isEmpty { rows.append((Self.humanize(key), Self.prettyDate(text))) }
        }
        return rows
    }

    private var body_: String? {
        for key in ["body", "description", "content", "text", "message"] {
            if let value = payload[key]?.string, !value.isEmpty { return value }
        }
        return nil
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            Text(Self.humanize(card.type.replacingOccurrences(of: "_preview", with: "")).uppercased())
                .font(.cb(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(CBColors.accent)
            Text(approvalTitle)
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            if !detailRows.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(detailRows, id: \.0) { label, value in
                        HStack(alignment: .firstTextBaseline, spacing: CBSpacing.s) {
                            Text(label).font(.cb(size: 12)).foregroundStyle(CBColors.muted).frame(width: 84, alignment: .leading)
                            Text(value).font(.cb(size: 13)).foregroundStyle(CBColors.fgSoft)
                        }
                    }
                }
            }
            if let text = body_ {
                Text(text).font(.cb(size: 13)).foregroundStyle(CBColors.fgSoft).lineLimit(8)
            }
            confirmationControls
        }
        .padding(CBSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
    }

    @ViewBuilder
    private var confirmationControls: some View {
        switch card.confirmation {
        case .pending, .none:
            HStack(spacing: CBSpacing.s) {
                Button { Task { await conversation.confirm(cardId: card.id, in: messageId, approve: true) } } label: {
                    Text("Approve")
                        .font(.cb(size: 13, weight: .semibold))
                        .foregroundStyle(CBColors.bg)
                        .padding(.horizontal, CBSpacing.l)
                        .frame(minHeight: 44)
                        .background(CBColors.fg, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                }
                .buttonStyle(.cbPress())
                Button { Task { await conversation.confirm(cardId: card.id, in: messageId, approve: false) } } label: {
                    Text("Decline")
                        .font(.cb(size: 13, weight: .medium))
                        .foregroundStyle(CBColors.mutedStrong)
                        .padding(.horizontal, CBSpacing.m)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.cbPress())
            }
        case .working:
            HStack(spacing: CBSpacing.s) {
                ProgressView().controlSize(.mini).tint(CBColors.accent)
                Text("Working on it…").font(.cb(size: 13)).foregroundStyle(CBColors.muted)
            }
        case .done(let note):
            Label(note, systemImage: "checkmark.circle").font(.cb(size: 13, weight: .medium)).foregroundStyle(CBColors.success)
        case .declined:
            Text("Declined").font(.cb(size: 13)).foregroundStyle(CBColors.muted)
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.triangle").font(.cb(size: 13)).foregroundStyle(CBColors.destructive)
        }
    }

    // MARK: - Disambiguation

    private var disambiguation: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            if let title = card.result?["title"]?.string {
                Text(title).font(.cb(size: 15, weight: .semibold)).foregroundStyle(CBColors.fg)
            }
            if let description = card.result?["description"]?.string {
                Text(description).font(.cb(size: 13)).foregroundStyle(CBColors.muted)
            }
            ForEach(Array((card.result?["options"]?.array ?? []).enumerated()), id: \.offset) { _, option in
                if let id = option["id"]?.string, let pendingId = card.pendingId {
                    let label = option["label"]?.string ?? option["title"]?.string ?? id
                    Button { conversation.select(pendingId: pendingId, optionId: id, label: label) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label).font(.cb(size: 14, weight: .medium)).foregroundStyle(CBColors.fg)
                            if let detail = option["description"]?.string ?? option["subtitle"]?.string {
                                Text(detail).font(.cb(size: 12)).foregroundStyle(CBColors.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(CBSpacing.m)
                        .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(conversation.isStreaming)
                }
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
    }

    // MARK: - Connect

    private var connect: some View {
        let name = card.result?["integrationName"]?.string ?? Self.humanize(card.result?["integrationType"]?.string ?? "an integration")
        let reconnect = card.result?["reason"]?.string == "reconnect_required"
        return HStack(spacing: CBSpacing.m) {
            Image(systemName: "link").foregroundStyle(CBColors.accent)
            Text(reconnect ? "Reconnect \(name) to continue." : "Connect \(name) to continue.")
                .font(.cb(size: 13)).foregroundStyle(CBColors.fgSoft)
            Spacer()
            if let onConnect {
                Button(reconnect ? "Reconnect" : "Connect") { onConnect(card.result?["integrationType"]?.string ?? "") }
                    .font(.cb(size: 13, weight: .semibold))
                    .foregroundStyle(CBColors.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
    }

    // MARK: - Generated file

    private var file: some View {
        let id = card.artifactId ?? card.result?["artifactId"]?.string ?? card.result?["id"]?.string
        let title = card.artifactTitle ?? card.result?["title"]?.string ?? "File"
        return HStack(spacing: CBSpacing.m) {
            Image(systemName: "doc.richtext").font(.cb(size: 18)).foregroundStyle(CBColors.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.cb(size: 14, weight: .semibold)).foregroundStyle(CBColors.fg).lineLimit(2)
                if let kind = card.result?["kind"]?.string { Text(kind.uppercased()).font(.cb(size: 10, weight: .semibold)).foregroundStyle(CBColors.muted) }
            }
            Spacer()
            if let id {
                Button {
                    Task {
                        openingFile = true
                        if let url = await conversation.artifactURL(id: id) {
                            openURL(url)
                        } else if conversation.notice == nil {
                            conversation.notice = "That file isn't ready to open yet."
                        }
                        openingFile = false
                    }
                } label: {
                    if openingFile { ProgressView().controlSize(.small) } else { Text("Open") }
                }
                .font(.cb(size: 13, weight: .semibold))
                .foregroundStyle(CBColors.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(openingFile)
                .accessibilityLabel("Open \(title)")
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
    }

    // MARK: - Information list

    private var listItems: [(String, String?)]? {
        guard let object = card.result?.object else { return nil }
        switch card.type {
        case "web_search_results":
            return (object["results"]?.array ?? []).prefix(5).compactMap { item in
                guard let title = item["title"]?.string, !title.isEmpty else { return nil }
                return (title, item["url"]?.string.flatMap { URL(string: $0)?.host() }.map { $0.replacingOccurrences(of: "www.", with: "") })
            }
        case "people_search_results":
            return (object["people"]?.array ?? []).prefix(5).compactMap { item in
                guard let name = item["name"]?.string, !name.isEmpty else { return nil }
                let role = [item["title"]?.string, item["company"]?.string].compactMap { $0 }.joined(separator: ", ")
                return (name, role.isEmpty ? nil : role)
            }
        case "web_page", "person_profile":
            // The answer quotes what matters; the raw page or profile adds nothing.
            return nil
        default:
            break
        }
        for (_, value) in object.sorted(by: { $0.key < $1.key }) {
            guard let array = value.array, let first = array.first, first.object != nil else { continue }
            return array.prefix(5).compactMap { item in
                let title = ["title", "name", "summary", "subject", "key"].lazy.compactMap { item[$0]?.string }.first
                guard let title else { return nil }
                let detail = ["startTime", "date", "status", "updatedAt"].lazy.compactMap { item[$0]?.string }.first
                return (title, detail.map(Self.prettyDate))
            }
        }
        return nil
    }

    private func list(_ items: [(String, String?)]) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.s) {
            Text((ChatToolLabels.labels[card.name] != nil ? ChatToolLabels.label(for: card.name, state: .complete) : Self.humanize(card.type)).uppercased())
                .font(.cb(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(CBColors.muted)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline) {
                    Text(item.0).font(.cb(size: 13)).foregroundStyle(CBColors.fgSoft).lineLimit(2)
                    Spacer()
                    if let detail = item.1 { Text(detail).font(.cb(size: 11)).foregroundStyle(CBColors.muted).lineLimit(1) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
    }

    // MARK: - Helpers

    nonisolated static func humanize(_ value: String) -> String {
        // ALL_CAPS ("COMPLETED", "IN_PROGRESS") is a word, not camelCase.
        let source = value == value.uppercased() ? value.lowercased() : value
        var out = ""
        for (i, ch) in source.replacingOccurrences(of: "_", with: " ").enumerated() {
            if ch.isUppercase, i > 0 { out += " " }
            out.append(ch)
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces).lowercased()
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    nonisolated static func prettyDate(_ value: String) -> String {
        // Unix seconds or milliseconds.
        if let number = Double(value), number > 1_000_000_000 {
            let date = Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        // ALL_CAPS statuses read as words.
        if value == value.uppercased(), value.rangeOfCharacter(from: .letters) != nil, !value.contains(" ") || value.count < 24 {
            return humanize(value)
        }
        guard let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value)) else { return value }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }
}
