import Testing
@testable import Chat

@Suite struct ChatToolLabelsTests {
    @Test(arguments: [
        ("webSearch", "Searching the web"),
        ("fetchWebPage", "Fetching a web page"),
        ("findPeople", "Looking up people"),
        ("lookupPerson", "Looking up contact details"),
        ("getUpcomingEvents", "Checking your calendar"),
        ("createArtifact", "Creating a file"),
    ])
    func knownToolsUseDesktopLabels(tool: String, label: String) {
        #expect(ChatToolLabels.label(for: tool) == label)
    }

    @Test func completeAndErrorStatesRewriteTheVerb() {
        #expect(ChatToolLabels.label(for: "webSearch", state: .complete) == "Searched the web")
        #expect(ChatToolLabels.label(for: "webSearch", state: .error) == "Couldn't search the web")
        #expect(ChatToolLabels.label(for: "lookupPerson", state: .complete) == "Looked up contact details")
        #expect(ChatToolLabels.label(for: "fetchWebPage", state: .error) == "Couldn't fetch a web page")
    }

    @Test(arguments: [
        ("listLinearIssues", "Looking up linear issues"),
        ("getHTTPStatus", "Loading http status"),
        ("stopBrowserSession", "Stopping browser session"),
        ("delegateTask", "Delegating task"),
        ("steerAgent", "Steering agent"),
    ])
    func unknownCamelCaseToolsGetAHumanLabel(tool: String, label: String) {
        #expect(ChatToolLabels.label(for: tool) == label)
    }

    @Test(arguments: ["web_search", "Search", "x", "", "tool", "42Tool"])
    func toolsWithoutACamelCaseVerbFallBackToGenericLabel(tool: String) {
        #expect(ChatToolLabels.label(for: tool) == "Working on it")
    }

    @Test func everyKnownToolHasALabelThatIsNotItsIdentifier() {
        for (tool, label) in ChatToolLabels.labels {
            #expect(label != tool)
            #expect(!label.isEmpty)
        }
    }

    @Test func symbolsFallBackSensibly() {
        #expect(ChatToolLabels.symbol(for: "webSearch") == "magnifyingglass")
        #expect(ChatToolLabels.symbol(for: "fetchWebPage") == "link")
        #expect(ChatToolLabels.symbol(for: "getCalendarEventsForDate") == "calendar")
        #expect(ChatToolLabels.symbol(for: "somethingNew") == "sparkle")
    }
}
