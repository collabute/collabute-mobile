import SwiftUI

/// Renders the Markdown Collabute's AI writes (meeting briefs, chat answers):
/// headings, bullet and numbered lists, tables, block quotes, code blocks, rules and
/// paragraphs, with inline bold / italic / code / links. Lines are parsed as
/// they arrive, so a streaming answer renders as it grows.
public struct CBMarkdown: View {
    let text: String
    let font: Font
    let color: Color
    let isStreaming: Bool
    @ScaledMetric(relativeTo: .body) private var minimumColumnWidth: CGFloat = 108

    /// - Parameter isStreaming: the text is still growing. Its intermediate
    ///   versions are never shown again, so they stay out of the caches and
    ///   don't evict the finished messages around them.
    public init(_ text: String, font: Font = CBTypography.body, color: Color = CBColors.fg, isStreaming: Bool = false) {
        self.text = text
        self.font = font
        self.color = color
        self.isStreaming = isStreaming
    }

    public var body: some View {
        let blocks = isStreaming ? Self.blocks(text) : Self.cachedBlocks(text)
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                // Only the last block of a growing text is still changing.
                view(for: block, cache: !isStreaming || index < blocks.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(CBColors.accent)
        // Persian, Arabic, Hebrew: lay the blocks out right to left.
        .environment(\.layoutDirection, Self.isRightToLeft(text) ? .rightToLeft : .leftToRight)
    }

    /// True when the first letter in the text is from a right-to-left script.
    nonisolated public static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
        return false
    }

    // MARK: - Blocks

    enum Block: Sendable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullets([String])
        case numbered([String])
        case quote(String)
        case code(String)
        case table(rows: [[String]], alignments: [Alignment])
        case rule
    }

    nonisolated static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var bullets: [String] = []
        var numbered: [String] = []
        var quote: [String] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
            if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
            if !numbered.isEmpty { blocks.append(.numbered(numbered)); numbered = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: " "))); quote = [] }
        }

        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            index += 1
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil { code?.append(raw); continue }

            if line.isEmpty { flush(); continue }
            if line == "---" || line == "***" { flush(); blocks.append(.rule); continue }
            if let level = headingLevel(line) {
                flush()
                blocks.append(.heading(level: level, text: String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if isBullet(line) {
                if !paragraph.isEmpty || !numbered.isEmpty || !quote.isEmpty { flush() }
                bullets.append(String(line.dropFirst(2)))
                continue
            }
            if let item = numberedItem(line) {
                if !paragraph.isEmpty || !bullets.isEmpty || !quote.isEmpty { flush() }
                numbered.append(item)
                continue
            }
            if line.hasPrefix(">") {
                if !paragraph.isEmpty || !bullets.isEmpty || !numbered.isEmpty { flush() }
                quote.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
                continue
            }
            if line.contains("|"), let table = tableBlock(header: line, lines: lines, next: &index) {
                flush()
                blocks.append(table)
                continue
            }
            if !bullets.isEmpty || !numbered.isEmpty || !quote.isEmpty { flush() }
            paragraph.append(line)
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// Wait for a matching delimiter row before committing to a table. Prose
    /// containing pipes and a partial header in a streaming reply stay intact.
    nonisolated private static func tableBlock(header: String, lines: [String], next: inout Int) -> Block? {
        guard next < lines.count, let separators = tableCells(lines[next]),
              let headings = tableCells(header), headings.count == separators.count else { return nil }
        var alignments: [Alignment] = []
        for separator in separators {
            var dashes = separator[...]
            if dashes.first == ":" { dashes = dashes.dropFirst() }
            if dashes.last == ":" { dashes = dashes.dropLast() }
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            alignments.append(separator.hasSuffix(":") ? (separator.hasPrefix(":") ? .center : .trailing) : .leading)
        }
        next += 1
        var rows = [headings]
        // A short row may still be arriving. Leave over-wide lines to the
        // regular parser rather than silently discarding extra cells.
        while next < lines.count, let row = tableCells(lines[next], inBody: true), row.count <= headings.count {
            rows.append(row)
            next += 1
        }
        return .table(rows: rows, alignments: alignments)
    }

    nonisolated private static func tableCells(_ raw: String, inBody: Bool = false) -> [String]? {
        guard raw.contains("|") else { return nil }
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.hasPrefix("```") else { return nil }
        // A new block can follow a table without a blank line. Keep single
        // dashes legal in delimiter rows, and explicit "| - item |" cells.
        if inBody, isBullet(line) || numberedItem(line) != nil || headingLevel(line) != nil || line.hasPrefix(">") {
            return nil
        }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in line {
            if character == "|", !escaped {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                if escaped, character == "|" { cell.removeLast() }
                cell.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        guard !cells.isEmpty else { return nil }
        if !cell.isEmpty { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        if line.hasPrefix("|") { cells.removeFirst() }
        return cells.isEmpty ? nil : cells
    }

    nonisolated private static func isBullet(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
    }

    nonisolated private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...4).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    nonisolated private static func numberedItem(_ line: String) -> String? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return String(rest.dropFirst(2))
    }

    // MARK: - Views

    @ViewBuilder
    private func view(for block: Block, cache: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Self.inline(text, cache: cache))
                .font(level == 1 ? .cbDisplay(size: 22, weight: .medium) : .cb(size: level == 2 ? 16 : 15, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, level <= 2 ? CBSpacing.xs : 0)
        case .paragraph(let text):
            Text(Self.inline(text, cache: cache))
                .font(font)
                .foregroundStyle(color)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: CBSpacing.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: CBSpacing.s) {
                        Circle().fill(CBColors.muted).frame(width: 4, height: 4).offset(y: -3)
                        Text(Self.inline(item, cache: cache)).font(font).foregroundStyle(color).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .numbered(let items):
            VStack(alignment: .leading, spacing: CBSpacing.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: CBSpacing.s) {
                        Text("\(index + 1).").font(.cbMono(size: 13)).foregroundStyle(CBColors.muted)
                        Text(Self.inline(item, cache: cache)).font(font).foregroundStyle(color).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let text):
            HStack(spacing: CBSpacing.m) {
                Rectangle().fill(CBColors.accent.opacity(0.6)).frame(width: 2)
                Text(Self.inline(text, cache: cache)).font(font).italic().foregroundStyle(CBColors.fgSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.cbMono(size: 12))
                    .foregroundStyle(CBColors.fgSoft)
                    .padding(CBSpacing.m)
            }
            .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
        case .table(let rows, let alignments):
            table(rows, alignments: alignments, cache: cache)
        case .rule:
            Rectangle().fill(CBColors.hair).frame(height: 0.5)
        }
    }

    /// Share the viewport across columns until wrapping would get too tight.
    /// At larger text sizes or with many columns only the table scrolls sideways.
    private func table(_ rows: [[String]], alignments: [Alignment], cache: Bool) -> some View {
        let minimum = minimumColumnWidth
        let shape = RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous)
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    if row > 0 {
                        Rectangle().fill(CBColors.hairStrong).frame(height: 0.5)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(rows[row].indices, id: \.self) { column in
                            let alignment = alignments[column]
                            Text(Self.inline(rows[row][column], cache: cache))
                                .font(row == 0 ? font.weight(.semibold) : font)
                                .foregroundStyle(color)
                                .multilineTextAlignment(alignment == .trailing ? .trailing : alignment == .center ? .center : .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(CBSpacing.s)
                                .containerRelativeFrame(.horizontal, alignment: alignment) { width, _ in
                                    max(minimum, width / CGFloat(alignments.count))
                                }
                                .accessibilityAddTraits(row == 0 ? .isHeader : [])
                        }
                    }
                    .background(row == 0 ? CBColors.secondary : Color.clear)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(CBColors.card)
        .clipShape(shape)
        .overlay(shape.strokeBorder(CBColors.hairStrong, lineWidth: 0.5))
    }

    /// Inline Markdown (bold, italic, code, links). Links keep only web and
    /// mail schemes: AI output can't hand the user a `javascript:`, `tel:`,
    /// `file:` or another app's URL. Parsed once per distinct text, so a
    /// streamed answer only re-parses the block that is still growing.
    nonisolated public static func inline(_ text: String, cache: Bool = true) -> AttributedString {
        let key = text as NSString
        if let hit = inlineCache.object(forKey: key) { return hit.value }
        var parsed = (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        )) ?? AttributedString(text)
        let unsafe = parsed.runs.compactMap { run in run.link.map { isSafeLink($0) ? nil : run.range } ?? nil }
        for range in unsafe { parsed[range].link = nil }
        if cache { inlineCache.setObject(Box(parsed), forKey: key) }
        return parsed
    }

    nonisolated public static func isSafeLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto"].contains(scheme)
    }

    nonisolated static func cachedBlocks(_ text: String) -> [Block] {
        let key = text as NSString
        if let hit = blockCache.object(forKey: key) { return hit.value }
        let parsed = blocks(text)
        blockCache.setObject(Box(parsed), forKey: key)
        return parsed
    }

    final class Box<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    // NSCache is thread-safe; entries are immutable boxes.
    nonisolated(unsafe) static let inlineCache: NSCache<NSString, Box<AttributedString>> = {
        let cache = NSCache<NSString, Box<AttributedString>>()
        cache.countLimit = 600
        return cache
    }()

    nonisolated(unsafe) private static let blockCache: NSCache<NSString, Box<[Block]>> = {
        let cache = NSCache<NSString, Box<[Block]>>()
        cache.countLimit = 120
        return cache
    }()
}
