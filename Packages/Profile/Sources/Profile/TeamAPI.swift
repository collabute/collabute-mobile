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

public struct BillingStatusResponse: Codable, Sendable {
    public let subscribed: Bool
    public let status: String?
    public let currentTier: String       // "free" | "small_teams" | "big_teams"
    public let billingInterval: String?  // "monthly" | "annual"
    public let currentPeriodEnd: String?

    public var displayTier: String {
        switch currentTier {
        case "free":        return "Free"
        case "small_teams": return "Small teams"
        case "big_teams":   return "Big teams"
        default:            return currentTier.capitalized
        }
    }

    public var displayInterval: String? {
        billingInterval.map { $0.capitalized }
    }
}

public struct BillingPortalResponse: Codable, Sendable {
    public let url: String
}

public struct TeamAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    // MARK: - Team

    public func listMembers() async throws -> [TeamMember] {
        let response: MembersResponse = try await client.get("/api/team/members")
        return response.members
    }

    // MARK: - Integrations

    public func listIntegrations() async throws -> [IntegrationSetting] {
        let response: IntegrationsResponse = try await client.get("/api/team/integrations")
        return response.integrations
    }

    /// Generates a one-time OAuth bootstrap URL for the given provider.
    /// Caller opens the returned `connectUrl` in ASWebAuthenticationSession.
    public func integrationCode(provider: String) async throws -> IntegrationCodeResponse {
        try await client.post("/api/auth/integration-code", body: IntegrationCodeBody(provider: provider))
    }

    // MARK: - Billing

    public func billingStatus() async throws -> BillingStatusResponse {
        try await client.get("/api/billing/status")
    }

    /// Creates a Stripe Customer Portal session. Caller opens the returned
    /// `url` in Safari / ASWebAuthenticationSession.
    public func billingPortal(returnUrl: String = "collabute-mobile://billing/success") async throws -> BillingPortalResponse {
        try await client.post("/api/billing/portal", body: BillingPortalBody(returnUrl: returnUrl))
    }

    // MARK: - Wire bodies

    private struct MembersResponse: Codable, Sendable {
        let members: [TeamMember]
    }

    private struct IntegrationsResponse: Codable, Sendable {
        let integrations: [IntegrationSetting]
    }

    private struct IntegrationCodeBody: Codable, Sendable {
        let provider: String
    }

    private struct BillingPortalBody: Codable, Sendable {
        let returnUrl: String
    }
}
