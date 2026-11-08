import SwiftUI
import DesignSystem

/// Minimal markdown rendering matching `screen-chat.jsx:MDText`:
/// - `**bold**` → bolded, white text
/// - `- ` prefix on a line → bullet (accent dot + text)
/// - blank lines → vertical spacer
///
/// Uses `AttributedString(markdown:)` for inline formatting which already
/// handles bold + italic + links. Bullets are rendered structurally with
/// an HStack so we can tint the dot with the accent colour.
struct MDText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        let blocks = parse(text)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .blank:
                    Color.clear.frame(height: 6)
                case .paragraph(let attr):
                    Text(attr)
                case .bullet(let attr):
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .foregroundStyle(CBColors.accent)
                            .frame(width: 10, alignment: .center)
                            .baselineOffset(1)
                        Text(attr)
                    }
                }
            }
        }
        .font(.system(size: 14.5))
        .foregroundStyle(CBColors.fg)
        .lineSpacing(3)
    }

    // MARK: - Parse

    enum Block {
        case paragraph(AttributedString)
        case bullet(AttributedString)
        case blank
    }

    private func parse(_ raw: String) -> [Block] {
        raw.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .blank }
            if trimmed.hasPrefix("- ") {
                let content = String(trimmed.dropFirst(2))
                return .bullet(Self.markdown(content))
            }
            return .paragraph(Self.markdown(trimmed))
        }
    }

    private static func markdown(_ s: String) -> AttributedString {
        do {
            var attr = try AttributedString(
                markdown: s,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            )
            // Accentuate **bold** segments with pure white for better contrast.
            for run in attr.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                attr[run.range].foregroundColor = .white
            }
            return attr
        } catch {
            return AttributedString(s)
        }
    }
}
