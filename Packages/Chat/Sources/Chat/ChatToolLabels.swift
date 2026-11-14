import Foundation

/// What a tool call is doing, in words, as desktop shows it
/// (`features/chat/components/artifacts/types.ts`: TOOL_LABELS, TOOL_ICONS,
/// getToolLabel). Unknown tools get a label built from their name, never the
/// raw identifier.
enum ChatToolLabels {
    enum State { case active, complete, error }

    static func label(for tool: String, state: State = .active) -> String {
        apply(labels[tool] ?? humanize(tool), state: state)
    }

    /// An SF Symbol standing in for desktop's icon for the tool.
    static func symbol(for tool: String) -> String {
        if let symbol = symbols[tool] { return symbol }
        let lower = tool.lowercased()
        if lower.contains("calendar") || lower.contains("schedule") { return "calendar" }
        if lower.contains("meeting") { return "video" }
        if lower.contains("email") { return "envelope" }
        if lower.contains("slack") || lower.contains("teams") { return "bubble.left.and.bubble.right" }
        if lower.contains("task") || lower.hasPrefix("github") { return "checklist" }
        return "sparkle"
    }

    static let labels: [String: String] = [
        "getUpcomingEvents": "Checking your calendar",
        "getUpcomingCalendarEvents": "Checking your calendar",
        "getRecentMeetings": "Finding your meetings",
        "getMeetingSummary": "Loading meeting summary",
        "searchMeetings": "Searching your meetings",
        "getTaskSuggestions": "Finding action items",
        "getMeetingTaskSuggestions": "Looking for task suggestions",
        "getCalendarEventsForDate": "Checking your calendar",
        "prepareCreateCalendarEvent": "Setting up a calendar event",
        "prepareCreateSchedule": "Setting up a routine",
        "searchEmails": "Searching your emails",
        "prepareCreateEmail": "Drafting an email",
        "fetchWorkspaceContext": "Loading your workspace",
        "getProjectStatus": "Checking project status",
        "getMyTasks": "Pulling up your tasks",
        "getRecentActivity": "Checking recent activity",
        "getOverdueTasks": "Looking for overdue tasks",
        "searchTasks": "Searching your tasks",
        "prepareCreateTask": "Preparing a new task",
        "prepareBulkCreateTasks": "Preparing your tasks",
        "prepareBulkUpdateTasks": "Updating your tasks",
        "prepareUpdateTask": "Updating the task",
        "prepareAssignTask": "Assigning the task",
        "prepareImplementTask": "Preparing implementation",
        "confirmAction": "Waiting for your confirmation",
        "getSlackConversations": "Fetching Slack messages",
        "searchSlackMessages": "Searching Slack",
        "listSlackChannels": "Looking up Slack channels",
        "getSlackChannelInfo": "Loading channel info",
        "listSlackUsers": "Looking up Slack users",
        "getSlackUserInfo": "Loading user info",
        "getSlackThreadReplies": "Fetching thread replies",
        "sendSlackMessage": "Sending your message",
        "getTeamsConversations": "Fetching Teams messages",
        "searchTeamsMessages": "Searching Teams",
        "listTeamsChannels": "Looking up Teams channels",
        "getTeamsChannelInfo": "Loading channel info",
        "listTeamsUsers": "Looking up Teams users",
        "getTeamsUserInfo": "Loading user info",
        "getTeamsThreadReplies": "Fetching thread replies",
        "prepareSendTeamsMessage": "Preparing your message",
        "listVercelTeams": "Loading your Vercel teams",
        "listVercelProjects": "Loading your Vercel projects",
        "getVercelProject": "Loading project details",
        "listVercelDeployments": "Checking your deployments",
        "getVercelDeployment": "Loading deployment details",
        "getVercelDeploymentBuildLogs": "Diagnosing the build failure",
        "getVercelRuntimeLogs": "Investigating runtime issues",
        "getVercelBillingCharges": "Pulling up billing charges",
        "summarizeVercelBilling": "Summarizing your billing",
        "findVercelBillingOptimizationGaps": "Finding cost savings",
        "getVercelAccessLink": "Creating an access link",
        "fetchVercelUrl": "Loading the deployment URL",
        "githubSearchIssues": "Searching GitHub issues",
        "githubGetIssue": "Loading GitHub issue",
        "githubSearchPullRequests": "Searching GitHub pull requests",
        "githubGetPullRequest": "Loading GitHub pull request",
        "githubGetFile": "Reading GitHub file",
        "githubListWorkflowRuns": "Checking GitHub Actions",
        "githubProposeAction": "Preparing GitHub proposal",
        "posthogListProjects": "Loading PostHog projects",
        "posthogProjectStatus": "Checking PostHog project",
        "posthogListDashboards": "Loading PostHog dashboards",
        "posthogGetDashboard": "Loading PostHog dashboard",
        "posthogListInsights": "Loading PostHog insights",
        "posthogGetInsight": "Loading PostHog insight",
        "posthogAskAnalytics": "Querying PostHog analytics",
        "posthogValidateQuery": "Validating PostHog query",
        "posthogRunQuery": "Running PostHog query",
        "posthogListErrors": "Checking PostHog errors",
        "posthogGetError": "Loading PostHog error",
        "posthogWebAnalyticsDigest": "Loading PostHog web analytics",
        "posthogLlmCostSummary": "Loading PostHog LLM costs",
        "posthogSearchDocs": "Searching PostHog docs",
        "searchNotion": "Searching Notion",
        "getNotionPage": "Reading Notion page",
        "getNotionDataSource": "Loading Notion database",
        "queryNotionDataSource": "Querying Notion database",
        "prepareCreateNotionPage": "Drafting Notion page",
        "prepareUpdateNotionPage": "Drafting Notion update",
        "searchCompanyBrain": "Searching company brain",
        "getCompanyBrainSource": "Reading company brain source",
        "listCompanyBrainImports": "Loading company brain imports",
        "getCompanyBrainIngestionStatus": "Checking company brain ingestion",
        "prepareCompanyBrainIngestion": "Preparing company brain import",
        "prepareCompanyBrainCorrection": "Preparing company brain correction",
        "prepareCompanyBrainRemoval": "Preparing company brain removal",
        "requestDisambiguation": "Needs your selection",
        "resolveDisambiguationSelection": "Applying your selection",
        "createArtifact": "Creating a file",
        "webSearch": "Searching the web",
        "fetchWebPage": "Fetching a web page",
        "findPeople": "Looking up people",
        "lookupPerson": "Looking up contact details",
    ]

    private static let symbols: [String: String] = [
        "webSearch": "magnifyingglass",
        "fetchWebPage": "link",
        "findPeople": "magnifyingglass",
        "lookupPerson": "magnifyingglass",
        "searchNotion": "doc.text",
        "getNotionPage": "doc.text",
        "getNotionDataSource": "doc.text",
        "queryNotionDataSource": "doc.text",
        "prepareCreateNotionPage": "doc.text",
        "prepareUpdateNotionPage": "doc.text",
        "createArtifact": "doc.richtext",
        "requestDisambiguation": "checklist",
        "resolveDisambiguationSelection": "checklist",
        "confirmAction": "checklist",
    ]

    private static let transforms: [(active: String, complete: String, error: String)] = [
        ("Checking", "Checked", "Couldn't check"),
        ("Finding", "Found", "Couldn't find"),
        ("Loading", "Loaded", "Couldn't load"),
        ("Searching", "Searched", "Couldn't search"),
        ("Looking for", "Looked for", "Couldn't look for"),
        ("Looking up", "Looked up", "Couldn't look up"),
        ("Pulling up", "Pulled up", "Couldn't pull up"),
        ("Preparing", "Prepared", "Couldn't prepare"),
        ("Updating", "Updated", "Couldn't update"),
        ("Assigning", "Assigned", "Couldn't assign"),
        ("Waiting for", "Waiting for", "Couldn't complete"),
        ("Fetching", "Fetched", "Couldn't fetch"),
        ("Sending", "Sent", "Couldn't send"),
        ("Summarizing", "Summarized", "Couldn't summarize"),
        ("Investigating", "Investigated", "Couldn't investigate"),
        ("Diagnosing", "Diagnosed", "Couldn't diagnose"),
        ("Drafting", "Drafted", "Couldn't draft"),
        ("Setting up", "Set up", "Couldn't set up"),
        ("Requesting", "Requested", "Couldn't request"),
        ("Resolving", "Resolved", "Couldn't resolve"),
        ("Creating", "Created", "Couldn't create"),
        ("Removing", "Removed", "Couldn't remove"),
        ("Confirming", "Confirmed", "Couldn't confirm"),
        ("Delegating", "Delegated", "Couldn't delegate"),
    ]

    private static func apply(_ label: String, state: State) -> String {
        guard state != .active else { return label }
        for t in transforms {
            let replacement = state == .complete ? t.complete : t.error
            if label == t.active { return replacement }
            if label.hasPrefix(t.active + " ") { return replacement + label.dropFirst(t.active.count) }
        }
        return label
    }

    private static let verbs: [String: String] = [
        "prepare": "Preparing", "get": "Loading", "fetch": "Fetching", "list": "Looking up",
        "search": "Searching", "find": "Finding", "load": "Loading", "check": "Checking",
        "resolve": "Resolving", "send": "Sending", "create": "Creating", "update": "Updating",
        "delete": "Removing", "confirm": "Confirming", "summarize": "Summarizing", "request": "Requesting",
    ]

    /// "listLinearIssues" → "Looking up linear issues". Anything that isn't
    /// lowerCamelCase gets "Working on it".
    static func humanize(_ tool: String) -> String {
        guard let split = tool.firstIndex(where: \.isUppercase), split != tool.startIndex,
              tool[..<split].allSatisfy({ $0.isASCII && $0.isLowercase }) else { return "Working on it" }
        let prefix = String(tool[..<split])
        let gerund = verbs[prefix] ?? gerundOf(prefix)
        var words: [String] = []
        var current = ""
        let rest = Array(tool[split...])
        for (i, ch) in rest.enumerated() {
            let next = i + 1 < rest.count ? rest[i + 1] : nil
            let prev = i > 0 ? rest[i - 1] : nil
            let startsWord = ch.isUppercase && !current.isEmpty
                && (prev?.isLowercase == true || next?.isLowercase == true)
            if startsWord { words.append(current); current = "" }
            current.append(ch)
        }
        if !current.isEmpty { words.append(current) }
        return gerund.prefix(1).uppercased() + gerund.dropFirst() + " " + words.joined(separator: " ").lowercased()
    }

    /// "delegate" → "delegating", "stop" → "stopping", "steer" → "steering".
    static func gerundOf(_ verb: String) -> String {
        let vowels = Set("aeiou")
        if verb.count > 1, verb.hasSuffix("e"), !verb.hasSuffix("ee") { return verb.dropLast() + "ing" }
        let chars = Array(verb)
        if let last = chars.last, chars.count >= 2, !vowels.contains(last), !"wxy".contains(last),
           vowels.contains(chars[chars.count - 2]),
           chars.dropLast(2).allSatisfy({ !vowels.contains($0) }) {
            return verb + String(last) + "ing"
        }
        return verb + "ing"
    }
}
