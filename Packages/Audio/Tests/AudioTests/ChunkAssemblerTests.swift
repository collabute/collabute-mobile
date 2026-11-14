import Testing
@testable import Audio

struct ChunkAssemblerTests {
    private func append(_ assembler: inout ChunkAssembler, _ values: [Float]) {
        values.withUnsafeBufferPointer { assembler.append($0) }
    }

    @Test func emitsWholeChunksInOrderWithSequenceNumbers() {
        var assembler = ChunkAssembler(samplesPerChunk: 4, capacityChunks: 4)
        append(&assembler, [1, 2, 3])
        #expect(assembler.takeChunks().isEmpty)
        append(&assembler, [4, 5, 6, 7, 8, 9])
        let chunks = assembler.takeChunks()
        #expect(chunks.map(\.sequence) == [0, 1])
        #expect(chunks.map(\.samples) == [[1, 2, 3, 4], [5, 6, 7, 8]])
        #expect(assembler.count == 1)
    }

    @Test func finishFlushesTheTrailingPartialChunk() {
        var assembler = ChunkAssembler(samplesPerChunk: 4, capacityChunks: 4)
        append(&assembler, [1, 2, 3, 4, 5, 6])
        _ = assembler.takeChunks()
        let tail = assembler.takeChunks(flushPartial: true)
        #expect(tail.map(\.sequence) == [1])
        #expect(tail.first?.samples == [5, 6])
        #expect(assembler.takeChunks(flushPartial: true).isEmpty)
    }

    @Test func wrapsAroundTheRingWithoutReordering() {
        var assembler = ChunkAssembler(samplesPerChunk: 3, capacityChunks: 2)
        var expected: [Float] = []
        var produced: [Float] = []
        for i in 0..<20 {
            let block: [Float] = [Float(i * 2), Float(i * 2 + 1)]
            expected += block
            append(&assembler, block)
            produced += assembler.takeChunks().flatMap(\.samples)
        }
        produced += assembler.takeChunks(flushPartial: true).flatMap(\.samples)
        #expect(produced == expected)
        #expect(assembler.overwrittenSamples == 0)
    }

    @Test func aWorkerThatFallsBehindLosesTheOldestSamplesAndCountsThem() {
        var assembler = ChunkAssembler(samplesPerChunk: 2, capacityChunks: 2)
        append(&assembler, [1, 2, 3, 4])
        append(&assembler, [5, 6])
        #expect(assembler.overwrittenSamples == 2)
        #expect(assembler.takeChunks().map(\.samples) == [[3, 4], [5, 6]])
    }

    @Test func aBlockLargerThanTheRingKeepsItsNewestSamples() {
        var assembler = ChunkAssembler(samplesPerChunk: 2, capacityChunks: 1)
        append(&assembler, [1, 2, 3, 4, 5])
        #expect(assembler.overwrittenSamples == 3)
        #expect(assembler.takeChunks().map(\.samples) == [[4, 5]])
    }

    @Test func resetStartsSequencesAgain() {
        var assembler = ChunkAssembler(samplesPerChunk: 1, capacityChunks: 4)
        append(&assembler, [1, 2])
        _ = assembler.takeChunks()
        assembler.reset()
        append(&assembler, [3])
        #expect(assembler.takeChunks().map(\.sequence) == [0])
    }

    @Test func levelMapsMinus50dBFSToSilenceAndFullScaleToOne() {
        #expect(normalizedLevel(rms: 0) == 0)
        #expect(normalizedLevel(rms: 0.001) == 0)
        #expect(normalizedLevel(rms: 1) == 1)
        let minus20dB = normalizedLevel(rms: 0.1)
        #expect(abs(minus20dB - 0.6) < 0.001)
    }

    @Test func chunkPayloadIsLittleEndianFloat32Base64() {
        let payload = BufferProcessor.makeChunkPayload(from: [1, -1], meetingId: "m", sequenceNumber: 7, sampleRateOut: 16_000, channelsOut: 1)
        #expect(payload.sequenceNumber == 7)
        #expect(payload.samples == 2)
        #expect(payload.duration == 2.0 / 16_000)
        let bytes = [UInt8](Data(base64Encoded: payload.data)!)
        #expect(bytes == [0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0x80, 0xBF])
    }
}

import Foundation
