import Foundation
import Testing
@testable import Realtime

@MainActor
@Suite struct OverviewStreamTests {
    func delta(_ sequence: Int, _ text: String) -> RealtimeEvent {
        .meetingOverviewDelta(MeetingOverviewDelta(meetingId: "m1", sequence: sequence, text: text))
    }

    @Test func deltasArePublishedTogetherAfterAShortWait() async throws {
        let center = CBNotificationCenter()
        center.ingest(.meetingOverviewStarted(MeetingOverviewStarted(meetingId: "m1")))
        for (i, word) in ["The ", "team ", "agreed"].enumerated() { center.ingest(delta(i, word)) }
        center.ingest(delta(1, "dup "))
        #expect(center.overviewStreams["m1"]?.text == "")
        try await Task.sleep(for: CBNotificationCenter.overviewFlushInterval * 3)
        #expect(center.overviewStreams["m1"]?.text == "The team agreed")
        #expect(center.overviewStreams["m1"]?.sequence == 2)

        center.ingest(delta(3, "."))
        try await Task.sleep(for: CBNotificationCenter.overviewFlushInterval * 3)
        #expect(center.overviewStreams["m1"]?.text == "The team agreed.")
    }

    @Test func theFinalBriefIsNotOverwrittenByBufferedDeltas() async throws {
        let center = CBNotificationCenter()
        center.activeMeetingId = "m1"
        center.ingest(delta(0, "Draft"))
        center.ingest(.meetingOverviewCompleted(MeetingOverviewCompleted(meetingId: "m1", title: "Sync", brief: "Final brief", aiModel: "m")))
        try await Task.sleep(for: CBNotificationCenter.overviewFlushInterval * 3)
        #expect(center.overviewStreams["m1"]?.text == "Final brief")
        #expect(center.overviewStreams["m1"]?.isStreaming == false)
    }

    @Test func clearingDropsBufferedDeltas() async throws {
        let center = CBNotificationCenter()
        center.ingest(delta(0, "Someone else's words"))
        center.clearAll()
        try await Task.sleep(for: CBNotificationCenter.overviewFlushInterval * 3)
        #expect(center.overviewStreams.isEmpty)
    }
}
