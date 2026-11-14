import Foundation
import Networking

// Desktop's Settings › Connectors (integrations-settings.tsx): the same
// connectors, the same gateway endpoints, connected through the phone's
// OAuth return (`returnTo=mobile` → collabute-mobile://integrations/…).

/// The fixed connectors. Linear and the other Flow connectors come from
/// GET /api/mcp-connectors instead, like desktop's use-mcp-connector-tiles.
enum Connector: String, CaseIterable, Codable, Sendable {
    case google, outlook, icloud, caldav, calendly, calcom, vercel, github, slack, posthog, notion

    var name: String {
        switch self {
        case .google: return "Google Calendar"
        case .outlook: return "Outlook Calendar"
        case .icloud: return "iCloud Calendar"
        case .caldav: return "Other calendar"
        case .calendly: return "Calendly"
        case .calcom: return "Cal.com"
        case .vercel: return "Vercel"
        case .github: return "GitHub"
        case .slack: return "Slack"
        case .posthog: return "PostHog"
        case .notion: return "Notion"
        }
    }

    var blurb: String {
        switch self {
        case .google: return "Read upcoming calendar events for reminders"
        case .outlook: return "Read and write Outlook calendar events"
        case .icloud: return "Read and add events on your iCloud calendars"
        case .caldav: return "Fastmail, Yahoo, Zoho, Nextcloud or any CalDAV server"
        case .calendly, .calcom: return "Booking details and invitee answers on your meetings"
        case .vercel: return "Bring deployment context into your meetings"
        case .github: return "Read repos, issues, PRs, and Actions from the Collabute GitHub App"
        case .slack: return "Share meeting outcomes with your team"
        case .posthog: return "Dashboards, insights, and analytics for AI chat"
        case .notion: return "Let the AI read and update your Notion pages"
        }
    }

    var logo: String {
        switch self {
        case .google: return "GoogleCalendarLogo"
        case .outlook: return "OutlookLogo"
        case .icloud: return "ICloudLogo"
        case .caldav: return "CalDAVLogo"
        case .calendly: return "CalendlyLogo"
        case .calcom: return "CalcomLogo"
        case .vercel: return "VercelLogo"
        case .github: return "GitHubLogo"
        case .slack: return "SlackLogo"
        case .posthog: return "PostHogLogo"
        case .notion: return "NotionLogo"
        }
    }

    /// Workspace-wide connections an admin makes for everyone. The rest are
    /// personal to the signed-in user.
    var isOrgWide: Bool {
        switch self {
        case .vercel, .github, .slack, .posthog: return true
        default: return false
        }
    }

    /// Paid-plan connectors (desktop's premium gate).
    var isPremium: Bool { self == .vercel || self == .slack }

    /// Org-settings key for "Who can use" (gateway /api/team/integrations).
    var accessSettingType: String? { isOrgWide ? rawValue : nil }

    var isCaldav: Bool { self == .icloud || self == .caldav }
}

/// One connector's state, the fields every card needs.
struct ConnectorState: Codable, Sendable, Equatable {
    var connected = false
    var needsReauth = false
    /// Account, workspace or project the connection is for.
    var label: String?
    /// False when the gateway has the provider switched off (booking providers).
    var available = true

    static let off = ConnectorState()
}

/// A per-user Flow connector from GET /api/mcp-connectors (desktop `McpConnectorStatus`).
struct McpConnector: Codable, Sendable, Identifiable, Equatable {
    let provider: String
    let displayName: String
    let available: Bool
    let connected: Bool
    let status: String
    let accountLabel: String?
    let lastError: String?

    var id: String { provider }
    var needsReauth: Bool { status == "error" }
}

/// A CalDAV account (desktop `CaldavAccount`).
struct CaldavAccount: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let preset: String
    let username: String
    let email: String?
    let displayName: String?
    let status: String
    let lastError: String?

    var isICloud: Bool { preset == "icloud" }
    var needsReauth: Bool { status == "needs_reauth" }
}

/// Everything the Connectors screen shows; cached so it opens instantly.
struct ConnectorsSnapshot: Codable, Sendable, Equatable {
    var states: [Connector: ConnectorState] = [:]
    var mcp: [McpConnector] = []
    var caldavAccounts: [CaldavAccount] = []

    subscript(_ connector: Connector) -> ConnectorState {
        states[connector] ?? .off
    }
}

enum CaldavPreset: String, CaseIterable, Identifiable, Sendable {
    case icloud, fastmail, yahoo, zoho, nextcloud, generic
    var id: String { rawValue }

    var label: String {
        switch self {
        case .icloud: return "iCloud"
        case .fastmail: return "Fastmail"
        case .yahoo: return "Yahoo"
        case .zoho: return "Zoho"
        case .nextcloud: return "Nextcloud"
        case .generic: return "Other server"
        }
    }

    var needsServerURL: Bool { self == .nextcloud || self == .generic }
}

/// What the OAuth return said.
enum ConnectorCallback: Equatable {
    case success
    /// MCP connectors park the grant; the app claims it (POST …/claim).
    case pending(claim: String)
    case failed(String)

    init(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        switch value("status") {
        case "success": self = .success
        case "pending":
            if let claim = value("claim"), !claim.isEmpty { self = .pending(claim: claim) } else { self = .failed("oauth_failed") }
        default: self = .failed(value("error") ?? "oauth_failed")
        }
    }

    /// Gateway error codes (safeOAuthErrorCode) in words.
    static func message(for code: String) -> String {
        switch code {
        case "access_denied": return "You cancelled the connection."
        case "invalid_state", "state_expired", "expired_state": return "The connection took too long. Try again."
        case "already_connected": return "It's already connected."
        default: return "The connection didn't go through. Try again."
        }
    }
}

extension TeamAPI {
    // MARK: Status

    /// All statuses at once. A failed lookup counts as not connected, like
    /// desktop's Promise.allSettled snapshot.
    func connectorsSnapshot() async -> ConnectorsSnapshot {
        async let google = simpleStatus("/api/google-oauth/status")
        async let outlook = simpleStatus("/api/microsoft-oauth/status")
        async let calendly = simpleStatus("/api/calendly-oauth/status")
        async let calcom = simpleStatus("/api/calcom-oauth/status")
        async let vercel = simpleStatus("/api/vercel/status")
        async let github = simpleStatus("/api/github/status")
        async let slack = simpleStatus("/api/slack/status")
        async let posthog = simpleStatus("/api/posthog/status")
        async let notion = simpleStatus("/api/notion/status")
        async let mcp = mcpConnectors()
        async let caldav = caldavAccounts()

        var snapshot = ConnectorsSnapshot()
        snapshot.states = [
            .google: await google, .outlook: await outlook,
            .calendly: await calendly, .calcom: await calcom,
            .vercel: await vercel, .github: await github, .slack: await slack,
            .posthog: await posthog, .notion: await notion,
        ]
        snapshot.mcp = await mcp ?? []
        let accounts = await caldav ?? []
        snapshot.caldavAccounts = accounts
        for (connector, list) in [(Connector.icloud, accounts.filter(\.isICloud)), (.caldav, accounts.filter { !$0.isICloud })] {
            snapshot.states[connector] = ConnectorState(
                connected: !list.isEmpty,
                needsReauth: list.contains(where: \.needsReauth),
                label: list.count == 1 ? (list[0].email ?? list[0].username) : (list.isEmpty ? nil : "\(list.count) accounts")
            )
        }
        return snapshot
    }

    /// The status endpoints disagree on field names; read whichever is there.
    private struct AnyStatus: Decodable {
        let connected: Bool?
        let isConnected: Bool?
        let needsReauth: Bool?
        let available: Bool?
        let status: String?
        let email: String?
        let displayName: String?
        let accountName: String?
        let accountEmail: String?
        let workspaceName: String?
        let projectName: String?
        let organizationName: String?
    }

    private func simpleStatus(_ path: String) async -> ConnectorState {
        guard let raw: AnyStatus = try? await client.get(path) else { return .off }
        let connected = raw.connected ?? raw.isConnected ?? false
        return ConnectorState(
            connected: connected,
            needsReauth: raw.needsReauth == true || (connected && raw.status == "error"),
            label: raw.email ?? raw.workspaceName ?? raw.projectName ?? raw.accountName
                ?? raw.accountEmail ?? raw.displayName ?? raw.organizationName,
            available: raw.available ?? true
        )
    }

    private struct McpList: Decodable { let connectors: [McpConnector] }

    private func mcpConnectors() async -> [McpConnector]? {
        let list: McpList? = try? await client.get("/api/mcp-connectors")
        return list?.connectors
    }

    private struct CaldavList: Decodable { let accounts: [CaldavAccount] }

    private func caldavAccounts() async -> [CaldavAccount]? {
        let list: CaldavList? = try? await client.get("/api/caldav/accounts")
        return list?.accounts
    }

    // MARK: Connect

    private struct BookingAuthBody: Encodable, Sendable { let returnUri: String }

    /// The sign-in page to open for a connector. Every one comes back to
    /// collabute-mobile://integrations/….
    func connectURL(for connector: Connector) async throws -> URL {
        let response: OAuthURLResponse
        switch connector {
        case .google: response = try await client.get("/api/google-oauth/oauth/url?returnTo=mobile")
        case .outlook: response = try await client.get("/api/microsoft-oauth/oauth/url?returnTo=mobile")
        case .calendly, .calcom:
            response = try await client.post(
                "/api/\(connector.rawValue)-oauth/auth-url",
                body: BookingAuthBody(returnUri: "collabute-mobile://integrations/\(connector.rawValue)/complete")
            )
        case .slack: response = try await client.get("/api/slack/oauth/install-url?returnTo=mobile")
        case .vercel, .github, .posthog, .notion:
            response = try await client.get("/api/\(connector.rawValue)/oauth/url?returnTo=mobile")
        case .icloud, .caldav:
            throw APIError.invalidParameter("CalDAV connects with a password, not a web sign-in")
        }
        guard let url = URL(string: response.url), url.scheme == "https" else { throw APIError.invalidURL }
        return url
    }

    func mcpConnectURL(provider: String) async throws -> URL {
        try validatePathId(provider, name: "provider")
        let response: OAuthURLResponse = try await client.get("/api/mcp-connectors/\(provider)/oauth/url?returnTo=mobile")
        guard let url = URL(string: response.url), url.scheme == "https" else { throw APIError.invalidURL }
        return url
    }

    private struct ClaimBody: Encodable, Sendable { let claim: String }
    private struct ClaimResult: Decodable, Sendable { let connector: McpConnector }

    /// Activates the grant the OAuth callback parked under `claim`.
    func claimMcp(provider: String, claim: String) async throws -> McpConnector {
        try validatePathId(provider, name: "provider")
        let result: ClaimResult = try await client.post("/api/mcp-connectors/\(provider)/claim", body: ClaimBody(claim: claim))
        return result.connector
    }

    // MARK: Disconnect

    private struct NoBody: Encodable, Sendable {}

    func disconnect(_ connector: Connector) async throws {
        let path: String
        switch connector {
        case .google: path = "/api/google-oauth/disconnect"
        case .outlook: path = "/api/microsoft-oauth/disconnect"
        case .calendly, .calcom: path = "/api/\(connector.rawValue)-oauth/disconnect"
        case .vercel, .github, .slack, .posthog, .notion: path = "/api/\(connector.rawValue)/disconnect"
        case .icloud, .caldav: throw APIError.invalidParameter("Remove CalDAV accounts one by one")
        }
        let _: ActionSuccessResponse = try await client.post(path, body: NoBody())
    }

    func disconnectMcp(provider: String) async throws {
        try validatePathId(provider, name: "provider")
        let _: ActionSuccessResponse = try await client.post("/api/mcp-connectors/\(provider)/disconnect", body: NoBody())
    }

    // MARK: CalDAV

    private struct CaldavCreateBody: Encodable, Sendable {
        let preset: String
        let username: String
        let password: String
        let serverUrl: String?
    }

    func addCaldavAccount(preset: CaldavPreset, username: String, password: String, serverURL: String?) async throws -> CaldavAccount {
        try await client.post(
            "/api/caldav/accounts",
            body: CaldavCreateBody(preset: preset.rawValue, username: username, password: password, serverUrl: serverURL)
        )
    }

    private struct ReauthBody: Encodable, Sendable { let password: String }

    func reauthCaldavAccount(id: String, password: String) async throws -> CaldavAccount {
        try validatePathId(id, name: "account id")
        return try await client.post("/api/caldav/accounts/\(id)/reauth", body: ReauthBody(password: password))
    }

    func removeCaldavAccount(id: String) async throws {
        try validatePathId(id, name: "account id")
        let _: ActionSuccessResponse = try await client.delete("/api/caldav/accounts/\(id)")
    }
}
