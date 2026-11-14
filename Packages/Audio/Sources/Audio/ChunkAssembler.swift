import Foundation

/// Fixed-capacity sample store between the capture tap and the chunk worker.
/// The tap appends with `append` (a memcpy into storage allocated up front);
/// the worker takes whole chunks with `takeChunks`. If the worker falls a
/// full buffer behind, the oldest samples are overwritten and counted.
struct ChunkAssembler {
    let samplesPerChunk: Int
    private var storage: [Float]
    private var head = 0
    private(set) var count = 0
    private(set) var nextSequence = 0
    /// Samples overwritten because nothing read them in time.
    private(set) var overwrittenSamples = 0

    init(samplesPerChunk: Int, capacityChunks: Int = 16) {
        precondition(samplesPerChunk > 0 && capacityChunks > 0)
        self.samplesPerChunk = samplesPerChunk
        self.storage = [Float](repeating: 0, count: samplesPerChunk * capacityChunks)
    }

    var capacity: Int { storage.count }

    mutating func reset() {
        head = 0
        count = 0
        nextSequence = 0
        overwrittenSamples = 0
    }

    /// Copies samples in. Never allocates.
    mutating func append(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        var source = base
        var remaining = samples.count
        if remaining > capacity {
            overwrittenSamples += remaining - capacity
            source += remaining - capacity
            remaining = capacity
        }
        let overflow = count + remaining - capacity
        if overflow > 0 {
            head = (head + overflow) % capacity
            count -= overflow
            overwrittenSamples += overflow
        }
        let capacity = self.capacity
        var tail = (head + count) % capacity
        storage.withUnsafeMutableBufferPointer { dest in
            while remaining > 0 {
                let run = min(remaining, capacity - tail)
                (dest.baseAddress! + tail).update(from: source, count: run)
                source += run
                remaining -= run
                count += run
                tail = (tail + run) % capacity
            }
        }
    }

    /// Whole chunks in order with their sequence numbers. With
    /// `flushPartial`, a trailing partial chunk too (the end of a recording).
    mutating func takeChunks(flushPartial: Bool = false) -> [(sequence: Int, samples: [Float])] {
        var out: [(Int, [Float])] = []
        while count >= samplesPerChunk || (flushPartial && count > 0) {
            let size = min(count, samplesPerChunk)
            out.append((nextSequence, read(size)))
            nextSequence += 1
        }
        return out
    }

    private mutating func read(_ size: Int) -> [Float] {
        let capacity = self.capacity
        var result = [Float](repeating: 0, count: size)
        storage.withUnsafeBufferPointer { src in
            result.withUnsafeMutableBufferPointer { dest in
                let first = min(size, capacity - head)
                dest.baseAddress!.update(from: src.baseAddress! + head, count: first)
                if size > first {
                    (dest.baseAddress! + first).update(from: src.baseAddress!, count: size - first)
                }
            }
        }
        head = (head + size) % capacity
        count -= size
        return result
    }
}

/// RMS of a block mapped to 0…1 for a level meter: -50 dBFS and below is
/// silence, 0 dBFS is full scale.
func normalizedLevel(rms: Float) -> Double {
    let dbfs = rms > 0 ? 20 * log10f(rms) : -120
    return max(0, min(1, Double((dbfs + 50) / 50)))
}
