import Foundation

/// What the server said to one `audio:chunk` (meeting-service
/// `handleAudioChunk` acks `{ success, error? }`).
enum ChunkAck: Equatable, Sendable {
    case accepted
    /// The socket connected with a token the server didn't accept (it
    /// doesn't disconnect such sockets); the chunk can go again once
    /// re-authenticated.
    case unauthenticated
    /// Refused for good (meeting ended, not found, invalid payload).
    case rejected(String)
    /// No answer in time; may or may not have arrived.
    case noAck

    static let noAckMarker = "NO ACK"

    static func classify(_ data: [Any]) -> ChunkAck {
        if let marker = data.first as? String, marker == noAckMarker { return .noAck }
        guard let reply = data.first as? [String: Any] else { return .noAck }
        if reply["success"] as? Bool == true { return .accepted }
        let error = reply["error"] as? String ?? "Rejected"
        if error == "Not authenticated" { return .unauthenticated }
        return .rejected(error)
    }
}

/// Audio waiting for the server, oldest first, plus chunks sent and not yet
/// acknowledged. Holds at most `capacity` chunks; past that the oldest
/// waiting chunk is dropped and counted (desktop's offline buffer, about
/// three minutes of 500 ms chunks).
struct ChunkDeliveryQueue: Sendable {
    let capacity: Int
    private(set) var pending: [AudioChunkPayload] = []
    private(set) var inFlight: [Int: AudioChunkPayload] = [:]
    private(set) var deliveredChunks = 0
    /// Chunks dropped from a full buffer or refused by the server.
    private(set) var lostChunks = 0
    private(set) var lostSeconds: Double = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    var isEmpty: Bool { pending.isEmpty && inFlight.isEmpty }
    var count: Int { pending.count + inFlight.count }

    /// Seconds of audio not yet acknowledged.
    var heldSeconds: Double {
        pending.reduce(0) { $0 + $1.duration } + inFlight.values.reduce(0) { $0 + $1.duration }
    }

    mutating func enqueue(_ chunk: AudioChunkPayload) {
        pending.append(chunk)
        while count > capacity, !pending.isEmpty {
            lose(pending.removeFirst())
        }
    }

    /// Moves up to `max` waiting chunks in flight, oldest first.
    mutating func takeBatch(max: Int) -> [AudioChunkPayload] {
        let batch = Array(pending.prefix(Swift.max(0, max)))
        pending.removeFirst(batch.count)
        for chunk in batch { inFlight[chunk.sequenceNumber] = chunk }
        return batch
    }

    /// Settles an acknowledged chunk. Chunks the server may take later
    /// (no answer, not authenticated yet) go back in line in order.
    mutating func settle(sequence: Int, with ack: ChunkAck) {
        guard let chunk = inFlight.removeValue(forKey: sequence) else { return }
        switch ack {
        case .accepted:
            deliveredChunks += 1
        case .rejected:
            lose(chunk)
        case .unauthenticated, .noAck:
            insertInOrder([chunk])
        }
    }

    /// The link dropped: everything in flight waits again, in order.
    mutating func requeueInFlight() {
        guard !inFlight.isEmpty else { return }
        let returning = Array(inFlight.values)
        inFlight.removeAll()
        insertInOrder(returning)
    }

    /// Empties the queue, returning what was never acknowledged.
    mutating func removeAll() -> [AudioChunkPayload] {
        let left = (pending + inFlight.values).sorted { $0.sequenceNumber < $1.sequenceNumber }
        pending.removeAll()
        inFlight.removeAll()
        return left
    }

    private mutating func insertInOrder(_ chunks: [AudioChunkPayload]) {
        pending = (chunks + pending).sorted { $0.sequenceNumber < $1.sequenceNumber }
        while count > capacity, !pending.isEmpty {
            lose(pending.removeFirst())
        }
    }

    private mutating func lose(_ chunk: AudioChunkPayload) {
        lostChunks += 1
        lostSeconds += chunk.duration
    }
}
