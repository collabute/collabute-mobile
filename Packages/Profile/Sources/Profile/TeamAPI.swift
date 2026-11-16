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

    // MARK: - Account

    /// Permanently deletes the signed-in account (gateway `DELETE /api/users/me`).
    public func deleteAccount() async throws {
        let _: ActionSuccessResponse = try await client.delete("/api/users/me")
    }

    // MARK: - Wire bodies

    private struct IntegrationSettingsUpdateBody: Codable, Sendable {
        let enabled: Bool?
        let allowedRoles: [String]?
    }

    private struct BillingPortalBody: Codable, Sendable {
        let returnUrl: String
    }
}
