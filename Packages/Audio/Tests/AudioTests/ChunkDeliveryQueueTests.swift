import Testing
@testable import Audio

struct ChunkDeliveryQueueTests {
    private func chunk(_ seq: Int) -> AudioChunkPayload {
        AudioChunkPayload(meetingId: "m", sequenceNumber: seq, source: .microphone, timestamp: 0, duration: 0.5, sampleRate: 16_000, channels: 1, samples: 8_000, data: "")
    }

    @Test func overflowDropsTheOldestWaitingChunkAndCountsIt() {
        var queue = ChunkDeliveryQueue(capacity: 3)
        for seq in 0..<5 { queue.enqueue(chunk(seq)) }
        #expect(queue.pending.map(\.sequenceNumber) == [2, 3, 4])
        #expect(queue.lostChunks == 2)
        #expect(queue.lostSeconds == 1.0)
        #expect(queue.heldSeconds == 1.5)
    }

    @Test func chunksInFlightCountAgainstTheBuffer() {
        var queue = ChunkDeliveryQueue(capacity: 3)
        for seq in 0..<3 { queue.enqueue(chunk(seq)) }
        _ = queue.takeBatch(max: 2)
        queue.enqueue(chunk(3))
        #expect(queue.pending.map(\.sequenceNumber) == [3])
        #expect(queue.inFlight.keys.sorted() == [0, 1])
        #expect(queue.lostChunks == 1)
    }

    @Test func acceptedChunksLeaveAndRefusedOnesAreLost() {
        var queue = ChunkDeliveryQueue(capacity: 10)
        for seq in 0..<3 { queue.enqueue(chunk(seq)) }
        let batch = queue.takeBatch(max: 5)
        #expect(batch.map(\.sequenceNumber) == [0, 1, 2])
        queue.settle(sequence: 0, with: .accepted)
        queue.settle(sequence: 1, with: .rejected("Meeting is not in progress"))
        #expect(queue.deliveredChunks == 1)
        #expect(queue.lostChunks == 1)
        #expect(queue.count == 1)
    }

    @Test func unansweredAndUnauthenticatedChunksGoBackInOrder() {
        var queue = ChunkDeliveryQueue(capacity: 10)
        for seq in 0..<4 { queue.enqueue(chunk(seq)) }
        _ = queue.takeBatch(max: 2)
        queue.settle(sequence: 1, with: .noAck)
        queue.settle(sequence: 0, with: .unauthenticated)
        #expect(queue.pending.map(\.sequenceNumber) == [0, 1, 2, 3])
        #expect(queue.inFlight.isEmpty)
        #expect(queue.lostChunks == 0)
    }

    @Test func aDropRequeuesEverythingInFlightAheadOfNewerAudio() {
        var queue = ChunkDeliveryQueue(capacity: 10)
        for seq in 0..<3 { queue.enqueue(chunk(seq)) }
        _ = queue.takeBatch(max: 2)
        queue.enqueue(chunk(3))
        queue.requeueInFlight()
        #expect(queue.pending.map(\.sequenceNumber) == [0, 1, 2, 3])
        let next = queue.takeBatch(max: 1)
        #expect(next.map(\.sequenceNumber) == [0])
    }

    @Test func settlingAnUnknownSequenceChangesNothing() {
        var queue = ChunkDeliveryQueue(capacity: 10)
        queue.enqueue(chunk(0))
        queue.settle(sequence: 42, with: .accepted)
        #expect(queue.count == 1)
        #expect(queue.deliveredChunks == 0)
    }

    @Test func removeAllReturnsWhatWasNeverAcknowledgedInOrder() {
        var queue = ChunkDeliveryQueue(capacity: 10)
        for seq in 0..<4 { queue.enqueue(chunk(seq)) }
        _ = queue.takeBatch(max: 2)
        queue.settle(sequence: 0, with: .accepted)
        #expect(queue.removeAll().map(\.sequenceNumber) == [1, 2, 3])
        #expect(queue.isEmpty)
    }

    @Test func ackClassificationFollowsTheMeetingServiceReplies() {
        #expect(ChunkAck.classify([["success": true]]) == .accepted)
        #expect(ChunkAck.classify([["success": false, "error": "Not authenticated"]]) == .unauthenticated)
        #expect(ChunkAck.classify([["success": false, "error": "Meeting is not in progress"]]) == .rejected("Meeting is not in progress"))
        #expect(ChunkAck.classify([["success": false]]) == .rejected("Rejected"))
        #expect(ChunkAck.classify(["NO ACK"]) == .noAck)
        #expect(ChunkAck.classify([]) == .noAck)
    }
}
