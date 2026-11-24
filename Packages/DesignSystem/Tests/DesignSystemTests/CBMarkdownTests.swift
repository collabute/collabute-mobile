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
            case .rule: return "hr"
            }
        }
        #expect(kinds == ["h1:Title", "p:Intro line one line two", "ul:a|b", "ol:one|two", "q:quoted", "hr", "code:let x = 1"])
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
