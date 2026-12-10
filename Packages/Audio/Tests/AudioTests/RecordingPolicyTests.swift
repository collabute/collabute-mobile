import Foundation
import Networking
import Testing
@testable import Audio

@MainActor
struct MicrophoneArbiterTests {
    @Test func decisionMatrix() {
        #expect(MicrophoneArbiter.decide(holder: nil, newcomer: .flow) == .grant)
        #expect(MicrophoneArbiter.decide(holder: .meeting, newcomer: .flow) == .refuse(.meeting))
        #expect(MicrophoneArbiter.decide(holder: .meeting, newcomer: .obvee) == .refuse(.meeting))
        #expect(MicrophoneArbiter.decide(holder: .meeting, newcomer: .meeting) == .refuse(.meeting))
        #expect(MicrophoneArbiter.decide(holder: .flow, newcomer: .meeting) == .preempt(.flow))
        #expect(MicrophoneArbiter.decide(holder: .flow, newcomer: .obvee) == .preempt(.flow))
        #expect(MicrophoneArbiter.decide(holder: .obvee, newcomer: .flow) == .preempt(.obvee))
    }

    @Test func aRecordingTakesTheMicrophoneFromFlowAfterFlowLetsGo() throws {
        let arbiter = MicrophoneArbiter()
        var flowStopped = false
        let flow = try arbiter.acquire(.flow) { flowStopped = true }
        let meeting = try arbiter.acquire(.meeting) {}
        #expect(flowStopped)
        #expect(arbiter.currentOwner == .meeting)
        arbiter.release(flow)
        #expect(arbiter.currentOwner == .meeting)
        arbiter.release(meeting)
        #expect(arbiter.currentOwner == nil)
    }

    @Test func flowIsRefusedWhileARecordingRuns() throws {
        let arbiter = MicrophoneArbiter()
        _ = try arbiter.acquire(.meeting) {}
        #expect(throws: MicrophoneArbiter.Busy.self) { try arbiter.acquire(.flow) {} }
        #expect(arbiter.currentOwner == .meeting)
    }

    @Test func oneRecordingSlotAtATime() {
        let slot = RecordingSlot()
        let first = NSObject(), second = NSObject()
        #expect(slot.claim(first))
        #expect(slot.claim(first))
        #expect(!slot.claim(second))
        slot.release(second)
        #expect(slot.isHeld(by: first))
        slot.release(first)
        #expect(slot.claim(second))
    }

    /// A reminder's Record tap checks this before opening a second recorder.
    @Test func occupiedWhileAnyRecordingHoldsTheSlot() {
        let slot = RecordingSlot()
        let recording = NSObject()
        #expect(!slot.isOccupied)
        #expect(slot.claim(recording))
        #expect(slot.isOccupied)
        slot.release(NSObject())
        #expect(slot.isOccupied)
        slot.release(recording)
        #expect(!slot.isOccupied)
    }

    @Test func aReleasedOwnerFreesTheSlotEvenIfNeverReleased() {
        let slot = RecordingSlot()
        do {
            let gone = NSObject()
            #expect(slot.claim(gone))
        }
        #expect(slot.claim(NSObject()))
    }
}

struct MeetingEndRetryTests {
    @Test func backoffMatchesDesktop() {
        #expect(MeetingEndRetry.delays.map { $0.components.seconds } == [15, 30, 60, 120, 300, 600, 600])
        let total = MeetingEndRetry.delays.reduce(Duration.zero, +)
        #expect(total == .seconds(1_725))
    }

    @Test func retryableErrors() {
        #expect(MeetingEndRetry.shouldRetry(after: APIError.offline))
        #expect(MeetingEndRetry.shouldRetry(after: APIError.transport("x")))
        #expect(MeetingEndRetry.shouldRetry(after: APIError.unauthorized))
        #expect(MeetingEndRetry.shouldRetry(after: APIError.rateLimited(retryAfter: 5)))
        #expect(MeetingEndRetry.shouldRetry(after: APIError.server(status: 503, message: "")))
        #expect(MeetingEndRetry.shouldRetry(after: APIError.server(status: 408, message: "")))
        #expect(MeetingEndRetry.shouldRetry(after: MeetingEndRetry.TimedOut()))
        #expect(MeetingEndRetry.shouldRetry(after: URLError(.timedOut)))
        #expect(!MeetingEndRetry.shouldRetry(after: APIError.notFound))
        #expect(!MeetingEndRetry.shouldRetry(after: APIError.forbidden))
        #expect(!MeetingEndRetry.shouldRetry(after: APIError.server(status: 400, message: "")))
        #expect(!MeetingEndRetry.shouldRetry(after: APIError.server(status: 409, message: "")))
    }

    private final class Recorder: @unchecked Sendable {
        var waits: [Duration] = []
        var calls = 0
    }

    @Test func retriesWithBackoffUntilTheEndGoesThrough() async {
        let recorder = Recorder()
        let outcome = await MeetingEndRetry.run(immediately: false, sleep: { recorder.waits.append($0) }) {
            recorder.calls += 1
            if recorder.calls < 3 { throw APIError.offline }
        }
        #expect(outcome == .ended)
        #expect(recorder.calls == 3)
        #expect(recorder.waits == [.seconds(15), .seconds(30), .seconds(60)])
    }

    @Test func stopsOnANonRetryable4xx() async {
        let recorder = Recorder()
        let outcome = await MeetingEndRetry.run(immediately: true, sleep: { recorder.waits.append($0) }) {
            recorder.calls += 1
            throw recorder.calls == 1 ? APIError.server(status: 502, message: "") : APIError.notFound
        }
        #expect(outcome == .dropped)
        #expect(recorder.calls == 2)
        #expect(recorder.waits == [.seconds(15)])
    }

    @Test func givesUpAfterTheLastWait() async {
        let recorder = Recorder()
        let outcome = await MeetingEndRetry.run(immediately: true, sleep: { recorder.waits.append($0) }) {
            recorder.calls += 1
            throw APIError.offline
        }
        #expect(outcome == .gaveUp)
        #expect(recorder.calls == 8)
    }

    @Test func aTimeoutIsAFailureNotASuccess() async {
        await #expect(throws: MeetingEndRetry.TimedOut.self) {
            try await MeetingEndRetry.withDeadline(.milliseconds(20)) {
                try await Task.sleep(for: .seconds(5))
                return 1
            }
        }
        let value = try? await MeetingEndRetry.withDeadline(.seconds(5)) { 7 }
        #expect(value == 7)
    }
}

struct PendingMeetingEndsTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "pending-ends-\(UUID().uuidString)")!
    }

    @Test func eachAccountHasItsOwnList() {
        let store = defaults()
        let alice = PendingMeetingEnds(account: "alice", defaults: store)
        let bob = PendingMeetingEnds(account: "bob", defaults: store)
        alice.mark("m1", pending: true)
        bob.mark("m2", pending: true)
        #expect(alice.load() == ["m1"])
        #expect(bob.load() == ["m2"])
    }

    @Test func markingTwiceKeepsOneEntryAndEndingRemovesIt() {
        let store = PendingMeetingEnds(account: "a", defaults: defaults())
        store.mark("m1", pending: true)
        store.mark("m2", pending: true)
        store.mark("m1", pending: true)
        #expect(store.load() == ["m2", "m1"])
        store.mark("m2", pending: false)
        #expect(store.load() == ["m1"])
    }

    @Test func keepsTheNewestTwenty() {
        let store = PendingMeetingEnds(account: "a", defaults: defaults())
        for i in 0..<25 { store.mark("m\(i)", pending: true) }
        #expect(store.load().count == PendingMeetingEnds.limit)
        #expect(store.load().first == "m5")
        #expect(store.load().last == "m24")
    }
}
