import Foundation
import Testing
@testable import DesignSystem

@Suite struct CBMarkdownTests {
    private func links(_ markdown: String) -> [URL] {
        CBMarkdown.inline(markdown).runs.compactMap(\.link)
    }

    @Test func keepsWebAndMailLinks() {
        #expect(links("[site](https://collabute.ai) and [mail](mailto:a@b.co) and [plain](http://x.dev)").map(\.absoluteString)
            == ["https://collabute.ai", "mailto:a@b.co", "http://x.dev"])
    }

    @Test(arguments: [
        "[x](javascript:alert(1))",
        "[x](tel:+15555550100)",
        "[x](file:///etc/passwd)",
        "[x](collabute://auth/callback?token=1)",
        "[x](shortcuts://run-shortcut?name=x)",
        "[x](relative/path)",
        "<sms:12345>",
    ])
    func stripsEveryOtherScheme(markdown: String) {
        #expect(links(markdown).isEmpty)
    }

    @Test func strippedLinkKeepsItsText() {
        let text = String(CBMarkdown.inline("Tap [here](javascript:void(0)) now").characters)
        #expect(text == "Tap here now")
    }

    @Test func schemeCheckIsCaseInsensitive() {
        #expect(CBMarkdown.isSafeLink(URL(string: "HTTPS://collabute.ai")!))
        #expect(!CBMarkdown.isSafeLink(URL(string: "JavaScript:alert(1)")!))
    }

    @Test func parsesBlocks() {
        let blocks = CBMarkdown.blocks("""
        # Title
        Intro line one
        line two

        - a
        - b
        1. one
        2) two
        > quoted
        ---
        ```
        let x = 1
        ```
        """)
        let kinds = blocks.map { block -> String in
            switch block {
            case .heading(let level, let text): return "h\(level):\(text)"
            case .paragraph(let text): return "p:\(text)"
            case .bullets(let items): return "ul:\(items.joined(separator: "|"))"
            case .numbered(let items): return "ol:\(items.joined(separator: "|"))"
            case .quote(let text): return "q:\(text)"
            case .code(let text): return "code:\(text)"
            case .table: return "table"
            case .rule: return "hr"
            }
        }
        #expect(kinds == ["h1:Title", "p:Intro line one line two", "ul:a|b", "ol:one|two", "q:quoted", "hr", "code:let x = 1"])
    }

    @Test func tableKeepsFormattingAlignmentAndSurroundingBlocks() throws {
        let blocks = CBMarkdown.blocks("""
        Next steps
        | Owner | Task | Due |
        | :--- | :---: | ---: |
        | **Priya** | A \\| B | Tue |
        Sam | [Review](https://example.com) |
        | Daniel | | Fri |
        - Follow up
        """)
        try #require(blocks.count == 3)
        guard case .paragraph("Next steps") = blocks[0],
              case .table(let rows, let alignments) = blocks[1],
              case .bullets(let bullets) = blocks[2] else {
            Issue.record("Expected a table between the intro and list")
            return
        }
        #expect(alignments == [.leading, .center, .trailing])
        #expect(rows == [
            ["Owner", "Task", "Due"],
            ["**Priya**", "A | B", "Tue"],
            ["Sam", "[Review](https://example.com)"],
            ["Daniel", "", "Fri"],
        ])
        #expect(bullets == ["Follow up"])
    }

    @Test(arguments: ["- ", "* ", "• ", "1. ", "2) ", "## ", "> ", "```"])
    func tableStopsAtFollowingBlockWithPipe(prefix: String) throws {
        let text = "Run `build | tee log`"
        let blocks = CBMarkdown.blocks("Owner | Task\n- | -\n| - item | # title |\n\(prefix)\(text)")
        try #require(blocks.count == 2)
        guard case .table(let rows, _) = blocks[0] else {
            Issue.record("Expected a table")
            return
        }
        #expect(rows == [["Owner", "Task"], ["- item", "# title"]])
        switch blocks[1] {
        case .bullets(let items), .numbered(let items): #expect(items == [text])
        case .quote(let value), .heading(_, let value): #expect(value == text)
        case .code: #expect(prefix == "```")
        default: Issue.record("Following block was lost")
        }
    }

    @Test func streamingTableKeepsPartialRowsAndExtraContent() {
        let header = "Owner | Task\n--- | "
        guard case .paragraph = CBMarkdown.blocks(header).first,
              case .table(let rows, _) = CBMarkdown.blocks(header + "---\n| Pri").first,
              case .paragraph(let extra) = CBMarkdown.blocks(header + "---\nA | B | C").last else {
            Issue.record("Expected a table only once the delimiter is complete")
            return
        }
        #expect(rows == [["Owner", "Task"], ["Pri"]])
        #expect(extra == "A | B | C")
    }

    @Test func ordinaryPipesAndFencedTablesStayUntouched() {
        let body = "Owner | Task\n--- | ---\nAlex | Review"
        guard case .code(let code) = CBMarkdown.blocks("```\n\(body)\n```").first,
              case .paragraph(let prose) = CBMarkdown.blocks("A | B\n--- | text").first else {
            Issue.record("Unexpected table")
            return
        }
        #expect(code == body)
        #expect(prose == "A | B --- | text")
    }

    @Test func unterminatedCodeFenceWhileStreamingStillRenders() {
        guard case .code(let code) = CBMarkdown.blocks("```swift\nlet a").last else {
            Issue.record("expected a code block")
            return
        }
        #expect(code == "let a")
    }

    @Test func cachedBlocksMatchFreshParse() {
        let text = "## Hi\n- one\n- two"
        #expect(CBMarkdown.cachedBlocks(text).count == CBMarkdown.blocks(text).count)
        #expect(CBMarkdown.cachedBlocks(text).count == 2)
    }

    @Test func detectsRightToLeftText() {
        #expect(CBMarkdown.isRightToLeft("سلام دنیا"))
        #expect(CBMarkdown.isRightToLeft("12 שלום"))
        #expect(!CBMarkdown.isRightToLeft("Hello سلام"))
    }

    @Test func growingTextStaysOutOfTheInlineCache() {
        let growing = "Streaming **answer** \(UUID().uuidString)"
        _ = CBMarkdown.inline(growing, cache: false)
        #expect(CBMarkdown.inlineCache.object(forKey: growing as NSString) == nil)
        let finished = "Finished **answer** \(UUID().uuidString)"
        let parsed = CBMarkdown.inline(finished)
        #expect(CBMarkdown.inlineCache.object(forKey: finished as NSString)?.value == parsed)
    }
}
