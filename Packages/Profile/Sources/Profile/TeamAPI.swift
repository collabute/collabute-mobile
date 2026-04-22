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

public struct TeamAPI: Sendable {
    let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func listMembers() async throws -> [TeamMember] {
        let response: MembersResponse = try await client.get("/api/team/members")
        return response.members
    }

    public func listIntegrations() async throws -> [IntegrationSetting] {
        let response: IntegrationsResponse = try await client.get("/api/team/integrations")
        return response.integrations
    }

    private struct MembersResponse: Codable, Sendable {
        let members: [TeamMember]
    }

    private struct IntegrationsResponse: Codable, Sendable {
        let integrations: [IntegrationSetting]
    }
}
