import Foundation
import os

/// Recording settings mirrored from iPhone SettingsPrefs so meetings recorded
/// on Apple Watch run the exact same transcription, diarization, summary and
/// task extraction pipeline as iOS.
public struct WatchRecordingOptions: Codable, Sendable, Equatable {
    public var autoTranscribe: Bool
    public var diarize: Bool
    public var hiFi: Bool
    public var autoSummary: Bool
    public var extractActions: Bool
    public var pushTasks: Bool

    public init(
        autoTranscribe: Bool = true,
        diarize: Bool = true,
        hiFi: Bool = false,
        autoSummary: Bool = true,
        extractActions: Bool = true,
        pushTasks: Bool = true
    ) {
        self.autoTranscribe = autoTranscribe
        self.diarize = diarize
        self.hiFi = hiFi
        self.autoSummary = autoSummary
        self.extractActions = extractActions
        self.pushTasks = pushTasks
    }
}

/// Compact calendar meeting summary synced to the wrist so users can tap an
/// upcoming meeting and record it linked to its calendar event.
public struct WatchUpcomingEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startTime: Date
    public let endTime: Date
    public let meetingUrl: String?
    public let attendeeCount: Int

    public init(
        id: String,
        title: String,
        startTime: Date,
        endTime: Date,
        meetingUrl: String?,
        attendeeCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.meetingUrl = meetingUrl
        self.attendeeCount = attendeeCount
    }

    public func isHappening(at now: Date) -> Bool {
        startTime <= now && endTime > now
    }
}

/// Live iPhone meeting recording snapshot mirrored to the Watch so the wrist
/// can show elapsed time and pause/resume/stop the iPhone recording.
public struct WatchActivePhoneRecording: Codable, Sendable, Equatable {
    public let meetingId: String?
    public let title: String
    public let startedAt: Date
    public let isPaused: Bool

    public init(meetingId: String?, title: String, startedAt: Date, isPaused: Bool) {
        self.meetingId = meetingId
        self.title = title
        self.startedAt = startedAt
        self.isPaused = isPaused
    }
}

/// Full signed-in state pushed from iPhone to Apple Watch via WatchConnectivity
/// applicationContext. Never stored in Watch UserDefaults; the bearer token is
/// extracted into Watch Keychain on receipt.
public struct WatchAuthContext: Codable, Sendable, Equatable {
    public let isSignedIn: Bool
    public let userId: String?
    public let userName: String?
    public let userEmail: String?
    public let organizationId: String?
    public let organizationName: String?
    public let accessToken: String?
    public let accessTokenExpiresAt: Date?
    public let voiceConsentGranted: Bool
    public let recordingOptions: WatchRecordingOptions
    public let upcomingEvents: [WatchUpcomingEvent]
    public let activePhoneRecording: WatchActivePhoneRecording?
    public let updatedAt: Date

    public init(
        isSignedIn: Bool,
        userId: String? = nil,
        userName: String? = nil,
        userEmail: String? = nil,
        organizationId: String? = nil,
        organizationName: String? = nil,
        accessToken: String? = nil,
        accessTokenExpiresAt: Date? = nil,
        voiceConsentGranted: Bool = false,
        recordingOptions: WatchRecordingOptions = .init(),
        upcomingEvents: [WatchUpcomingEvent] = [],
        activePhoneRecording: WatchActivePhoneRecording? = nil,
        updatedAt: Date = .now
    ) {
        self.isSignedIn = isSignedIn
        self.userId = userId
        self.userName = userName
        self.userEmail = userEmail
        self.organizationId = organizationId
        self.organizationName = organizationName
        self.accessToken = accessToken
        self.accessTokenExpiresAt = accessTokenExpiresAt
        self.voiceConsentGranted = voiceConsentGranted
        self.recordingOptions = recordingOptions
        self.upcomingEvents = upcomingEvents
        self.activePhoneRecording = activePhoneRecording
        self.updatedAt = updatedAt
    }

    public static func signedOut(at date: Date = .now) -> WatchAuthContext {
        WatchAuthContext(isSignedIn: false, updatedAt: date)
    }

    /// True when the carried access token is missing or within `buffer` seconds of expiring.
    public func tokenNeedsRefresh(now: Date = .now, buffer: TimeInterval = 60) -> Bool {
        guard let token = accessToken, !token.isEmpty else { return true }
        guard let expiresAt = accessTokenExpiresAt else { return false }
        return now.addingTimeInterval(buffer) >= expiresAt
    }

    /// Copy with the secret bearer token stripped, safe to persist as non-secret profile metadata.
    public var redactingToken: WatchAuthContext {
        WatchAuthContext(
            isSignedIn: isSignedIn,
            userId: userId,
            userName: userName,
            userEmail: userEmail,
            organizationId: organizationId,
            organizationName: organizationName,
            accessToken: nil,
            accessTokenExpiresAt: accessTokenExpiresAt,
            voiceConsentGranted: voiceConsentGranted,
            recordingOptions: recordingOptions,
            upcomingEvents: upcomingEvents,
            activePhoneRecording: activePhoneRecording,
            updatedAt: updatedAt
        )
    }
}

/// One finished Flow dictation sent from Apple Watch to iPhone so iPhone copies
/// it to UIPasteboard (and Apple Universal Clipboard) and saves it to Flow history.
public struct WatchFlowDelivery: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let text: String
    public let createdAt: Date

    public init(id: UUID = UUID(), text: String, createdAt: Date = .now) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
    }
}

/// Immediate reply from iPhone after receiving a WatchFlowDelivery.
public struct WatchClipboardResult: Codable, Sendable, Equatable {
    public let deliveryId: UUID
    /// True if iPhone wrote directly to UIPasteboard; false if iOS blocked
    /// background pasteboard writes and iPhone queued it with a notification.
    public let copiedImmediately: Bool
    /// When the copy was queued: true if iPhone could show a "tap to copy"
    /// alert (notifications allowed). Nil from older iPhone builds.
    public let alertPosted: Bool?

    public init(deliveryId: UUID, copiedImmediately: Bool, alertPosted: Bool? = nil) {
        self.deliveryId = deliveryId
        self.copiedImmediately = copiedImmediately
        self.alertPosted = alertPosted
    }
}

/// Lifecycle notification sent from Watch → iPhone when a Watch meeting starts
/// or finishes so iPhone immediately refreshes its Meetings list.
public struct WatchMeetingEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case started
        case finished
        case failed
    }

    public let kind: Kind
    public let meetingId: String?
    public let title: String?
    public let timestamp: Date

    public init(kind: Kind, meetingId: String?, title: String?, timestamp: Date = .now) {
        self.kind = kind
        self.meetingId = meetingId
        self.title = title
        self.timestamp = timestamp
    }
}

/// On-demand requests sent from Watch → iPhone over `WCSession.sendMessage`.
public enum WatchRemoteCommand: Codable, Sendable, Equatable {
    case refreshToken
    case requestContext
    case pausePhoneRecording
    case resumePhoneRecording
    case stopPhoneRecording
}

/// Fresh access token reply sent from iPhone → Watch after `.refreshToken`.
public struct WatchTokenReply: Codable, Sendable, Equatable {
    public let accessToken: String?
    public let expiresAt: Date?
    public let isSignedIn: Bool

    public init(accessToken: String?, expiresAt: Date?, isSignedIn: Bool) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.isSignedIn = isSignedIn
    }
}

/// Strongly-typed envelope for WatchConnectivity dictionaries (`sendMessage`,
/// `transferUserInfo`, `updateApplicationContext`). All structured values are
/// JSON-encoded into `Data` so WatchConnectivity's plist transport never drops
/// dates, optionals, or enums.
public enum WatchWire {
    public static let kindKey = "cb.kind"
    public static let payloadKey = "cb.payload"

    public enum Kind: String, Sendable {
        case authContext = "auth_context"
        case flowDelivery = "flow_delivery"
        case clipboardResult = "clipboard_result"
        case meetingEvent = "meeting_event"
        case remoteCommand = "remote_command"
        case tokenReply = "token_reply"
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encode<T: Encodable>(_ value: T, kind: Kind) throws -> [String: Any] {
        let data = try makeEncoder().encode(value)
        return [
            kindKey: kind.rawValue,
            payloadKey: data,
        ]
    }

    public static func kind(of message: [String: Any]) -> Kind? {
        guard let raw = message[kindKey] as? String else { return nil }
        return Kind(rawValue: raw)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from message: [String: Any], expectedKind: Kind) -> T? {
        guard kind(of: message) == expectedKind,
              let data = message[payloadKey] as? Data else { return nil }
        return try? makeDecoder().decode(type, from: data)
    }
}

/// Deduplicates WatchFlowDelivery IDs across `sendMessage` and `transferUserInfo`
/// so a dictation delivered over both paths is never copied or recorded twice.
public final class WatchDeliveryDeduplicator: Sendable {
    private let limit: Int
    private let state = OSAllocatedUnfairLock<[UUID]>(initialState: [])

    public init(limit: Int = 64) {
        self.limit = max(1, limit)
    }

    /// Returns `true` the first time `id` is seen; `false` for duplicates.
    public func claim(_ id: UUID) -> Bool {
        state.withLock { seen in
            if seen.contains(id) { return false }
            seen.append(id)
            if seen.count > limit {
                seen.removeFirst(seen.count - limit)
            }
            return true
        }
    }
}
