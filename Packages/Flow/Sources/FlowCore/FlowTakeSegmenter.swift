import Foundation

/// Cuts a dictation into pieces at natural pauses while it's being recorded,
/// so each piece can be transcribed in the background and the user only waits
/// for the last few seconds when they stop. Used where Flow can't stream
/// (Apple Watch transcribes over HTTPS).
///
/// Feed it 16-bit mono PCM chunks with their loudness (`loudness(of:)`).
public struct FlowTakeSegmenter: Sendable {
    public let bytesPerSecond: Int
    public let speechThreshold: Float
    private let minPieceBytes: Int
    private let pauseBytes: Int
    private let maxPieceBytes: Int
    private let searchBytes: Int

    /// Audio after the last cut.
    public private(set) var pending = Data()
    /// True once any chunk in the take was loud enough to be speech.
    public private(set) var heardSpeech = false
    /// True if the audio after the last cut contains speech.
    public private(set) var pendingHasSpeech = false
    /// How many pieces have been cut so far.
    public private(set) var piecesCut = 0
    private var quietBytes = 0
    private var recent: [(end: Int, level: Float)] = []

    /// - Parameters:
    ///   - minPieceSeconds: a pause only cuts a piece at least this long.
    ///   - pauseSeconds: how much quiet counts as a pause.
    ///   - maxPieceSeconds: without a pause, cut anyway at the quietest moment
    ///     of the last 1.5 s once a piece is this long.
    public init(
        bytesPerSecond: Int,
        speechThreshold: Float = 0.30,
        minPieceSeconds: Double = 5,
        pauseSeconds: Double = 0.45,
        maxPieceSeconds: Double = 20
    ) {
        self.bytesPerSecond = bytesPerSecond
        self.speechThreshold = speechThreshold
        self.minPieceBytes = Self.even(Double(bytesPerSecond) * minPieceSeconds)
        self.pauseBytes = Self.even(Double(bytesPerSecond) * pauseSeconds)
        self.maxPieceBytes = Self.even(Double(bytesPerSecond) * maxPieceSeconds)
        self.searchBytes = Self.even(Double(bytesPerSecond) * 1.5)
    }

    /// Adds a chunk. Returns a finished piece when this chunk completes one.
    public mutating func append(_ chunk: Data, level: Float) -> Data? {
        guard !chunk.isEmpty else { return nil }
        pending.append(chunk)
        if level >= speechThreshold {
            heardSpeech = true
            pendingHasSpeech = true
            quietBytes = 0
        } else {
            quietBytes += chunk.count
        }
        recent.append((end: pending.count, level: level))
        if recent.count > 96 { recent.removeFirst(recent.count - 96) }

        if pending.count >= minPieceBytes, pendingHasSpeech, quietBytes >= pauseBytes {
            // Cut in the middle of the pause so both sides keep some silence.
            return cut(at: pending.count - quietBytes / 2, restHasSpeech: false)
        }
        if pending.count >= maxPieceBytes {
            let windowStart = pending.count - searchBytes
            let quietest = recent.filter { $0.end >= windowStart }.min { $0.level < $1.level }
            return cut(at: quietest?.end ?? pending.count, restHasSpeech: true)
        }
        return nil
    }

    /// Ends the take. Returns the audio still to transcribe, or nil when it's
    /// shorter than `minBytes` or only the silence after earlier pieces.
    public mutating func finish(minBytes: Int) -> Data? {
        defer {
            pending = Data()
            recent = []
            quietBytes = 0
            pendingHasSpeech = false
        }
        // Only trust "no speech" when the detector heard speech earlier in this
        // take; if it never fired (quiet voice, odd mic), send everything.
        let onlySilence = piecesCut > 0 && heardSpeech && !pendingHasSpeech
        guard pending.count >= minBytes, !onlySilence else { return nil }
        return pending
    }

    private mutating func cut(at rawOffset: Int, restHasSpeech: Bool) -> Data? {
        let offset = min(pending.count, max(0, rawOffset & ~1))
        guard offset > 0 else { return nil }
        let piece = Data(pending.prefix(offset))
        let rest = Data(pending.dropFirst(offset))
        pending = rest
        quietBytes = restHasSpeech ? 0 : rest.count
        pendingHasSpeech = restHasSpeech && !rest.isEmpty
        recent = recent.compactMap { $0.end > offset ? (end: $0.end - offset, level: $0.level) : nil }
        piecesCut += 1
        return piece
    }

    private static func even(_ value: Double) -> Int { Int(value) & ~1 }

    /// RMS loudness of 16-bit PCM, mapped from −55…−15 dBFS to 0…1.
    public static func loudness(of pcm: Data) -> Float {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        var sum: Float = 0
        pcm.withUnsafeBytes { raw in
            for i in 0..<count {
                let sample = Float(raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                sum += sample * sample
            }
        }
        let rms = (sum / Float(count)).squareRoot() / 32_768
        let db = 20 * log10(max(rms, 1e-7))
        return min(1, max(0, (db + 55) / 40))
    }
}
