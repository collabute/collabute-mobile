import Foundation
import Networking

// Desktop's Settings › Notifications › Delivery: one delivery mode per
// category, stored on the gateway (GET/PUT /api/notification-preferences),
// so the phone and the Mac share it.

enum NotificationDelivery: String, Codable, CaseIterable, Sendable {
    case immediate = "IMMEDIATE"
    case batched = "BATCHED"
    case off = "OFF"

    var label: String {
        switch self {
        case .immediate: return "Immediate"
        case .batched: return "Batched"
        case .off: return "Off"
        }
    }
}

/// The categories desktop shows, in its order. The gateway also has
/// PRODUCT_TIPS, which desktop doesn't show either.
enum NotificationCategoryOption: String, CaseIterable, Sendable {
    case meetingSummary = "MEETING_SUMMARY"
    case ticketUpdate = "TICKET_UPDATE"
    case blockerAlert = "BLOCKER_ALERT"
    case integrations = "INTEGRATIONS"
    case agentMessages = "AGENT_MESSAGES"

    var label: String {
        switch self {
        case .meetingSummary: return "Meeting summaries"
        case .ticketUpdate: return "Ticket updates"
        case .blockerAlert: return "Blocker alerts"
        case .integrations: return "Connectors"
        case .agentMessages: return "Messages from agents"
        }
    }

    var detail: String {
        switch self {
        case .meetingSummary: return "Completed summaries, transcripts, and meeting overviews."
        case .ticketUpdate: return "Task suggestions, approvals, and provider ticket changes."
        case .blockerAlert: return "Important blockers found in meetings and follow-up work."
        case .integrations: return "Connections and disconnections for Slack, Teams, Google, Microsoft, and Notion."
        case .agentMessages: return "Notes Flow and your coding agents send you."
        }
    }

    /// The gateway sends agent messages right away even when Batched (a digest
    /// would drop the sender and link), so that row offers Immediate and Off.
    var choices: [NotificationDelivery] {
        self == .agentMessages ? [.immediate, .off] : NotificationDelivery.allCases
    }

    func effective(_ mode: NotificationDelivery) -> NotificationDelivery {
        mode == .batched && self == .agentMessages ? .immediate : mode
    }
}

struct NotificationPreference: Codable, Sendable, Equatable {
    let category: String
    let deliveryMode: String
}

private struct NotificationPreferencesBody: Codable, Sendable {
    let preferences: [NotificationPreference]
}

extension TeamAPI {
    /// Every category the gateway knows, with its mode (Immediate by default).
    func notificationPreferences() async throws -> [NotificationPreference] {
        let body: NotificationPreferencesBody = try await client.get("/api/notification-preferences")
        return body.preferences
    }

    /// Saves the given categories; returns the full list.
    func saveNotificationPreferences(_ preferences: [NotificationPreference]) async throws -> [NotificationPreference] {
        let body: NotificationPreferencesBody = try await client.put(
            "/api/notification-preferences",
            body: NotificationPreferencesBody(preferences: preferences)
        )
        return body.preferences
    }
}
