import Foundation
import Testing
@testable import WatchSync

@Suite("WatchSync wire codecs")
struct WatchSyncWireTests {
    @Test func authContextRoundTripsAndRedactsToken() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let context = WatchAuthContext(
            isSignedIn: true,
            userId: "u_1",
            userName: "Behrooz",
            userEmail: "behrooz@collabute.ai",
            organizationId: "org_1",
            organizationName: "Collabute",
            accessToken: "secret-jwt-token",
            accessTokenExpiresAt: now.addingTimeInterval(3600),
            voiceConsentGranted: true,
            recordingOptions: WatchRecordingOptions(autoTranscribe: true, diarize: true, hiFi: true, autoSummary: true, extractActions: false, pushTasks: false),
            upcomingEvents: [
                WatchUpcomingEvent(
                    id: "evt_1",
                    title: "Design Review",
                    startTime: now.addingTimeInterval(600),
                    endTime: now.addingTimeInterval(2400),
                    meetingUrl: "https://meet.google.com/abc-defg-hij",
                    attendeeCount: 4
                ),
            ],
            activePhoneRecording: WatchActivePhoneRecording(meetingId: "m_1", title: "Standup", startedAt: now, isPaused: false),
            updatedAt: now
        )

        let wire = try WatchWire.encode(context, kind: .authContext)
        #expect(WatchWire.kind(of: wire) == .authContext)

        let decoded = try #require(WatchWire.decode(WatchAuthContext.self, from: wire, expectedKind: .authContext))
        #expect(decoded == context)
        #expect(!decoded.tokenNeedsRefresh(now: now))
        #expect(decoded.tokenNeedsRefresh(now: now.addingTimeInterval(3560)))

        let redacted = decoded.redactingToken
        #expect(redacted.accessToken == nil)
        #expect(redacted.userId == "u_1")
        #expect(redacted.voiceConsentGranted)
    }

    @Test func flowDeliveryAndClipboardResultRoundTrip() throws {
        let delivery = WatchFlowDelivery(text: "Ship the Apple Watch app today.", createdAt: Date(timeIntervalSince1970: 1_800_000_123))
        let wire = try WatchWire.encode(delivery, kind: .flowDelivery)
        let decoded = try #require(WatchWire.decode(WatchFlowDelivery.self, from: wire, expectedKind: .flowDelivery))
        #expect(decoded == delivery)
        #expect(WatchWire.decode(WatchFlowDelivery.self, from: wire, expectedKind: .meetingEvent) == nil)

        let ack = WatchClipboardResult(deliveryId: delivery.id, copiedImmediately: true)
        let ackWire = try WatchWire.encode(ack, kind: .clipboardResult)
        let decodedAck = try #require(WatchWire.decode(WatchClipboardResult.self, from: ackWire, expectedKind: .clipboardResult))
        #expect(decodedAck == ack)

        let queued = WatchClipboardResult(deliveryId: delivery.id, copiedImmediately: false, alertPosted: true)
        let queuedWire = try WatchWire.encode(queued, kind: .clipboardResult)
        let decodedQueued = try #require(WatchWire.decode(WatchClipboardResult.self, from: queuedWire, expectedKind: .clipboardResult))
        #expect(decodedQueued.alertPosted == true)
        #expect(decodedQueued == queued)
    }

    @Test func remoteCommandsAndMeetingEventsRoundTrip() throws {
        for command in [WatchRemoteCommand.refreshToken, .requestContext, .pausePhoneRecording, .resumePhoneRecording, .stopPhoneRecording] {
            let wire = try WatchWire.encode(command, kind: .remoteCommand)
            #expect(WatchWire.decode(WatchRemoteCommand.self, from: wire, expectedKind: .remoteCommand) == command)
        }

        let event = WatchMeetingEvent(kind: .finished, meetingId: "m_42", title: "Product Sync", timestamp: Date(timeIntervalSince1970: 1_800_000_500))
        let eventWire = try WatchWire.encode(event, kind: .meetingEvent)
        #expect(WatchWire.decode(WatchMeetingEvent.self, from: eventWire, expectedKind: .meetingEvent) == event)
    }

    @Test func deduplicatorClaimsOnceAndEvictsOldest() {
        let dedupe = WatchDeliveryDeduplicator(limit: 2)
        let a = UUID()
        let b = UUID()
        let c = UUID()
        #expect(dedupe.claim(a))
        #expect(!dedupe.claim(a))
        #expect(dedupe.claim(b))
        #expect(dedupe.claim(c))
        // `a` was evicted when `c` pushed the count past 2.
        #expect(dedupe.claim(a))
    }

    @Test func signedOutContextHasNoSecretsOrMeetings() {
        let context = WatchAuthContext.signedOut()
        #expect(!context.isSignedIn)
        #expect(context.accessToken == nil)
        #expect(context.upcomingEvents.isEmpty)
        #expect(context.tokenNeedsRefresh())
    }
}
