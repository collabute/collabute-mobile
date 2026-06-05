import Foundation
import Networking

public struct TeamMember: Identifiable, Codable, Sendable {
    public let id: String
    public let userId: String
    public let name: String?
    public let email: String
    public let role: String
    public let jobTitle: String?
    public let image: String?
    public let joinedAt: Date
}

public struct IntegrationSetting: Identifiable, Codable, Sendable {
    public let id: String
    public let organizationId: String
    public let integrationType: String
    public let enabled: Bool
    public let allowedRoles: [String]
    public let installedBy: String?
    public let installedAt: Date?
    public let createdAt: Date
    public let updatedAt: Date
}

public struct IntegrationCodeResponse: Codable, Sendable {
    public let code: String
    public let expiresIn: Int
    public let connectUrl: String
}

public struct OAuthURLResponse: Codable, Sendable {
    public let url: String
}

public struct MyPermissionsResponse: Codable, Sendable {
    public let role: String?
    public let permissions: [String]
    public let organizationId: String?
}

public struct ActionSuccessResponse: Codable, Sendable {
    public let success: Bool?
    public let message: String?
}

// MARK: - Billing

public struct BillingStatusResponse: Codable, Sendable {
    public let subscribed: Bool
    public let status: String?
    public let currentTier: String       // "free" | "small_teams" | "big_teams"
    public let billingInterval: String?  // "monthly" | "annual"
    public let currentPeriodEnd: String?

    /// Marketing-facing label. Backend keeps the legacy `small_teams` /
    /// `big_teams` IDs; product calls them "Teams" and "Businesses".
    public var displayTier: String { displayTierLabel(currentTier) }

    public var displayInterval: String? {
        billingInterval.map { $0.capitalized }
    }
}

public struct BillingPortalResponse: Codable, Sendable {
    public let url: String
}

public struct BillingFreeQuota: Codable, Sendable {
    public let meetingsLimit: Int
    public let aiActionsLimit: Int
}

public struct BillingUsage: Codable, Sendable {
    public let meetingsUsed: Int
    public let aiActionsUsed: Int
}

public struct BillingGates: Codable, Sendable {
    public let canRecord: Bool
    public let canUseAI: Bool
    public let canUsePremiumIntegrations: Bool
    public let reason: String?
}

public struct BillingEntitlementResponse: Codable, Sendable {
    public let subscribed: Bool
    public let currentTier: String      // "free" | "small_teams" | "big_teams"
    public let requiredTier: String
    public let billingTeamSize: Int
    public let acceptedMemberCount: Int
    public let pendingInviteCount: Int
    public let freeQuota: BillingFreeQuota
    public let usage: BillingUsage
    public let gates: BillingGates
    public let requiresPlanUpgrade: Bool
    public let requiresSubscription: Bool?
}

/// Mirrors desktop `getDefaultPaidTier` ([shared/lib/billing.ts:99]).
public func getDefaultPaidTier(requiredTier: String) -> String {
    requiredTier == "big_teams" ? "big_teams" : "small_teams"
}

public func displayTierLabel(_ tier: String) -> String {
    switch tier {
    case "free":        return "Free"
    case "small_teams": return "Teams"
    case "big_teams":   return "Businesses"
    default:            return tier.capitalized
    }
}

// MARK: - Integrations status snapshot (mirrors desktop IntegrationsStatusSnapshot)

public struct GoogleCalendarStatus: Codable, Sendable {
    public let connected: Bool
    public let email: String?
    public static let disconnected = GoogleCalendarStatus(connected: false, email: nil)
}

public struct LinearIntegrationStatus: Codable, Sendable {
    public let connected: Bool
    public let teamId: String?
    public let teamName: String?
    public let lastSyncedAt: String?
    public static let disconnected = LinearIntegrationStatus(
        connected: false, teamId: nil, teamName: nil, lastSyncedAt: nil
    )
}

public struct JiraIntegrationStatus: Codable, Sendable {
    public let connected: Bool
    public let cloudId: String?
    public let siteUrl: String?
    public let siteName: String?
    public let projectId: String?
    public let projectName: String?
    public let lastSyncedAt: String?
    public static let disconnected = JiraIntegrationStatus(
        connected: false, cloudId: nil, siteUrl: nil, siteName: nil,
        projectId: nil, projectName: nil, lastSyncedAt: nil
    )
}

public struct SlackIntegrationStatus: Codable, Sendable {
    public let connected: Bool
    public let workspaceName: String?
    public let workspaceId: String?
    public let installedAt: String?
    public static let disconnected = SlackIntegrationStatus(
        connected: false, workspaceName: nil, workspaceId: nil, installedAt: nil
    )
}

public struct VercelCapabilities: Codable, Sendable {
    public let billingRead: Bool
    public let runtimeLogsRead: Bool
    public let deploymentsRead: Bool
}

public struct VercelIntegrationStatus: Codable, Sendable {
    public let connected: Bool
    public let accountName: String?
    public let accountEmail: String?
    public let scope: [String]?
    public let capabilities: VercelCapabilities?
    public let expiresAt: String?
    public let installedAt: String?
    public static let disconnected = VercelIntegrationStatus(
        connected: false, accountName: nil, accountEmail: nil, scope: nil,
        capabilities: nil, expiresAt: nil, installedAt: nil
    )
}

public struct IntegrationsStatusSnapshot: Codable, Sendable {
    public let google: GoogleCalendarStatus
    public let linear: LinearIntegrationStatus
    public let jira: JiraIntegrationStatus
    public let slack: SlackIntegrationStatus
    public let vercel: VercelIntegrationStatus

    public static let allDisconnected = IntegrationsStatusSnapshot(
        google: .disconnected,
        linear: .disconnected,
        jira: .disconnected,
        slack: .disconnected,
        vercel: .disconnected
    )
}

public struct LinearTeam: Identifiable, Codable, Sendable {
    public let id: String
    public let teamId: String
    public let name: String
    public let key: String
}

public struct JiraProject: Identifiable, Codable, Sendable {
    public let id: String
    public let projectId: String
    public let name: String
    public let key: String
}

public struct SlackChannel: Identifiable, Codable, Sendable {
    public let id: String
    public let name: String
    public let isPrivate: Bool
    public let isMember: Bool
}

public struct SlackChannelMonitor: Identifiable, Codable, Sendable {
    public let id: String
    public let organizationId: String
    public let channelId: String
    public let channelName: String?
    public let isActive: Bool
    public let filterKeywords: [String]?
    public let monitorThreads: Bool
    public let createdAt: String
    public let updatedAt: String
}

// MARK: - TeamAPI

public struct TeamAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    // MARK: - Team

    /// Backend (gateway team.controller.ts:57) returns a top-level array.
    public func listMembers() async throws -> [TeamMember] {
        try await client.get("/api/team/members")
    }

    // MARK: - Integrations (org settings)

    /// Backend (gateway team.controller.ts:140) returns a top-level array of
    /// org-level integration *settings* (enabled flag, allowedRoles). For
    /// real OAuth connection state, use `integrationsStatus()`.
    public func listIntegrationSettings() async throws -> [IntegrationSetting] {
        try await client.get("/api/team/integrations")
    }

    public func myPermissions() async throws -> MyPermissionsResponse {
        try await client.get("/api/team/my-permissions")
    }

    public func updateIntegrationSettings(
        type: String,
        allowedRoles: [String]? = nil,
        enabled: Bool? = nil
    ) async throws -> IntegrationSetting {
        try validatePathId(type, name: "integration type")
        return try await client.patch(
            "/api/team/integrations/\(type)",
            body: IntegrationSettingsUpdateBody(enabled: enabled, allowedRoles: allowedRoles)
        )
    }

    // MARK: - Integrations (per-provider OAuth status snapshot)

    /// Mirrors desktop `IPC_CHANNELS.INTEGRATIONS_GET_ALL_STATUS`
    /// (handlers.ts:3994). Fans out to five per-provider `/status` endpoints
    /// in parallel; failed lookups degrade to disconnected (Promise.allSettled
    /// semantics).
    public func integrationsStatus() async throws -> IntegrationsStatusSnapshot {
        async let google: GoogleCalendarStatus = fetchGoogleStatus()
        async let linear: LinearIntegrationStatus = fetchLinearStatus()
        async let jira: JiraIntegrationStatus = fetchJiraStatus()
        async let slack: SlackIntegrationStatus = fetchSlackStatus()
        async let vercel: VercelIntegrationStatus = fetchVercelStatus()

        return IntegrationsStatusSnapshot(
            google: await google,
            linear: await linear,
            jira: await jira,
            slack: await slack,
            vercel: await vercel
        )
    }

    private func fetchGoogleStatus() async -> GoogleCalendarStatus {
        struct Raw: Decodable { let connected: Bool?; let email: String? }
        guard let raw: Raw = try? await client.get("/api/google-oauth/status") else {
            return .disconnected
        }
        return GoogleCalendarStatus(connected: raw.connected ?? false, email: raw.email)
    }

    private func fetchLinearStatus() async -> LinearIntegrationStatus {
        struct Raw: Decodable {
            let isConnected: Bool?
            let defaultTeamId: String?
            let defaultTeamName: String?
            let installedAt: String?
        }
        guard let raw: Raw = try? await client.get("/api/linear/status") else {
            return .disconnected
        }
        return LinearIntegrationStatus(
            connected: raw.isConnected ?? false,
            teamId: raw.defaultTeamId,
            teamName: raw.defaultTeamName,
            lastSyncedAt: raw.installedAt
        )
    }

    private func fetchJiraStatus() async -> JiraIntegrationStatus {
        struct Raw: Decodable {
            let isConnected: Bool?
            let cloudId: String?
            let siteUrl: String?
            let siteName: String?
            let defaultProjectId: String?
            let defaultProjectName: String?
            let installedAt: String?
        }
        guard let raw: Raw = try? await client.get("/api/jira/status") else {
            return .disconnected
        }
        return JiraIntegrationStatus(
            connected: raw.isConnected ?? false,
            cloudId: raw.cloudId,
            siteUrl: raw.siteUrl,
            siteName: raw.siteName,
            projectId: raw.defaultProjectId,
            projectName: raw.defaultProjectName,
            lastSyncedAt: raw.installedAt
        )
    }

    private func fetchSlackStatus() async -> SlackIntegrationStatus {
        struct Raw: Decodable {
            let connected: Bool?
            let workspaceName: String?
            let workspaceId: String?
            let installedAt: String?
        }
        guard let raw: Raw = try? await client.get("/api/slack/status") else {
            return .disconnected
        }
        return SlackIntegrationStatus(
            connected: raw.connected ?? false,
            workspaceName: raw.workspaceName,
            workspaceId: raw.workspaceId,
            installedAt: raw.installedAt
        )
    }

    private func fetchVercelStatus() async -> VercelIntegrationStatus {
        struct RawCapabilities: Decodable {
            let billingRead: Bool?
            let runtimeLogsRead: Bool?
            let deploymentsRead: Bool?
        }
        struct Raw: Decodable {
            let isConnected: Bool?
            let accountName: String?
            let accountEmail: String?
            let scope: [String]?
            let capabilities: RawCapabilities?
            let expiresAt: String?
            let installedAt: String?
        }
        guard let raw: Raw = try? await client.get("/api/vercel/status") else {
            return .disconnected
        }
        let caps = raw.capabilities.map {
            VercelCapabilities(
                billingRead: $0.billingRead == true,
                runtimeLogsRead: $0.runtimeLogsRead == true,
                deploymentsRead: $0.deploymentsRead == true
            )
        }
        return VercelIntegrationStatus(
            connected: raw.isConnected ?? false,
            accountName: raw.accountName,
            accountEmail: raw.accountEmail,
            scope: raw.scope,
            capabilities: caps,
            expiresAt: raw.expiresAt,
            installedAt: raw.installedAt
        )
    }

    // MARK: - Connect flow

    /// Legacy mobile bootstrap route. Retained for compatibility only; Slack
    /// now uses the backend-owned desktop install URL with mobile return mode.
    public func integrationCode(provider: String) async throws -> IntegrationCodeResponse {
        try await client.post("/api/auth/integration-code", body: IntegrationCodeBody(provider: provider))
    }

    /// Per-provider OAuth URL. Used for `linear`, `jira`, `vercel` (each has
    /// `GET /api/{provider}/oauth/url` returning `{url}`).
    public func providerOAuthURL(provider: String) async throws -> OAuthURLResponse {
        try validatePathId(provider, name: "provider")
        return try await client.get("/api/\(provider)/oauth/url?returnTo=mobile")
    }

    public func googleOAuthURL() async throws -> OAuthURLResponse {
        try await client.get("/api/google-oauth/oauth/url?returnTo=mobile")
    }

    public func slackOAuthURL() async throws -> OAuthURLResponse {
        try await client.get("/api/slack/oauth/install-url?returnTo=mobile")
    }

    public func disconnect(provider: String) async throws {
        try validatePathId(provider, name: "provider")
        let _: ActionSuccessResponse = try await client.post(
            "/api/\(provider)/disconnect",
            body: EmptyBody()
        )
    }

    public func disconnectGoogle() async throws {
        let _: ActionSuccessResponse = try await client.post("/api/google-oauth/disconnect", body: EmptyBody())
    }

    public func linearTeams() async throws -> [LinearTeam] {
        try await client.get("/api/linear/teams")
    }

    public func setLinearDefaultTeam(teamId: String) async throws -> LinearIntegrationStatus {
        let raw: LinearStatusBody = try await client.post(
            "/api/linear/teams/default",
            body: LinearDefaultTeamBody(teamId: teamId)
        )
        return raw.toStatus()
    }

    public func jiraProjects() async throws -> [JiraProject] {
        try await client.get("/api/jira/projects")
    }

    public func setJiraDefaultProject(projectId: String) async throws -> JiraIntegrationStatus {
        let raw: JiraStatusBody = try await client.post(
            "/api/jira/default-project",
            body: JiraDefaultProjectBody(projectId: projectId)
        )
        return raw.toStatus()
    }

    public func slackChannels() async throws -> [SlackChannel] {
        try await client.get("/api/slack/channels")
    }

    public func slackChannelMonitors() async throws -> [SlackChannelMonitor] {
        try await client.get("/api/slack/channel-monitors")
    }

    public func createSlackChannelMonitor(channel: SlackChannel) async throws -> SlackChannelMonitor {
        try await client.post(
            "/api/slack/channel-monitors",
            body: CreateSlackChannelMonitorBody(channelId: channel.id, channelName: channel.name)
        )
    }

    public func updateSlackChannelMonitor(
        id: String,
        isActive: Bool? = nil,
        monitorThreads: Bool? = nil
    ) async throws -> SlackChannelMonitor {
        try validatePathId(id, name: "monitor id")
        return try await client.patch(
            "/api/slack/channel-monitors/\(id)",
            body: UpdateSlackChannelMonitorBody(isActive: isActive, monitorThreads: monitorThreads)
        )
    }

    public func deleteSlackChannelMonitor(id: String) async throws {
        try validatePathId(id, name: "monitor id")
        let _: ActionSuccessResponse = try await client.delete("/api/slack/channel-monitors/\(id)")
    }

    // MARK: - Billing

    public func billingStatus() async throws -> BillingStatusResponse {
        try await client.get("/api/billing/status")
    }

    public func billingEntitlement() async throws -> BillingEntitlementResponse {
        try await client.get("/api/billing/entitlement")
    }

    /// Creates a Stripe Customer Portal session. Caller opens the returned
    /// `url` in Safari / ASWebAuthenticationSession.
    public func billingPortal(returnUrl: String = "collabute-mobile://billing/success") async throws -> BillingPortalResponse {
        try await client.post("/api/billing/portal", body: BillingPortalBody(returnUrl: returnUrl))
    }

    // MARK: - Wire bodies

    private struct IntegrationCodeBody: Codable, Sendable {
        let provider: String
    }

    private struct EmptyBody: Codable, Sendable {}

    private struct IntegrationSettingsUpdateBody: Codable, Sendable {
        let enabled: Bool?
        let allowedRoles: [String]?
    }

    private struct LinearDefaultTeamBody: Codable, Sendable {
        let teamId: String
    }

    private struct JiraDefaultProjectBody: Codable, Sendable {
        let projectId: String
    }

    private struct CreateSlackChannelMonitorBody: Codable, Sendable {
        let channelId: String
        let channelName: String
        let monitorThreads = true
    }

    private struct UpdateSlackChannelMonitorBody: Codable, Sendable {
        let isActive: Bool?
        let monitorThreads: Bool?
    }

    private struct BillingPortalBody: Codable, Sendable {
        let returnUrl: String
    }

    private struct LinearStatusBody: Codable, Sendable {
        let isConnected: Bool?
        let defaultTeamId: String?
        let defaultTeamName: String?
        let installedAt: String?

        func toStatus() -> LinearIntegrationStatus {
            LinearIntegrationStatus(
                connected: isConnected ?? false,
                teamId: defaultTeamId,
                teamName: defaultTeamName,
                lastSyncedAt: installedAt
            )
        }
    }

    private struct JiraStatusBody: Codable, Sendable {
        let isConnected: Bool?
        let cloudId: String?
        let siteUrl: String?
        let siteName: String?
        let defaultProjectId: String?
        let defaultProjectName: String?
        let installedAt: String?

        func toStatus() -> JiraIntegrationStatus {
            JiraIntegrationStatus(
                connected: isConnected ?? false,
                cloudId: cloudId,
                siteUrl: siteUrl,
                siteName: siteName,
                projectId: defaultProjectId,
                projectName: defaultProjectName,
                lastSyncedAt: installedAt
            )
        }
    }
}
