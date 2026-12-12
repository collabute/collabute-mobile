import Foundation
import Testing
@testable import FlowCore

struct FlowTakeSegmenterTests {
    // 1 kHz "audio" keeps the tests small: 2,000 bytes per second, 100 ms chunks.
    private let bps = 2_000
    private let chunk = Data(count: 200)
    private let loud: Float = 0.8
    private let quiet: Float = 0.05

    private func feed(_ s: inout FlowTakeSegmenter, seconds: Double, level: Float) -> [Data] {
        var pieces: [Data] = []
        for _ in 0..<Int(seconds * 10) {
            if let piece = s.append(chunk, level: level) { pieces.append(piece) }
        }
        return pieces
    }

    @Test func cutsAtAPauseAfterTheMinimumLength() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        #expect(feed(&s, seconds: 6, level: loud).isEmpty)
        let pieces = feed(&s, seconds: 0.5, level: quiet)
        #expect(pieces.count == 1)
        // 6 s of speech plus half of the 0.5 s pause.
        #expect(pieces[0].count == 6 * bps + bps / 4)
        #expect(s.pending.count == bps / 4)
        #expect(!s.pendingHasSpeech)
    }

    @Test func aShortPauseEarlyDoesNotCut() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        _ = feed(&s, seconds: 2, level: loud)
        #expect(feed(&s, seconds: 1, level: quiet).isEmpty)
        #expect(s.piecesCut == 0)
    }

    @Test func silenceAloneNeverCutsAtAPause() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        #expect(feed(&s, seconds: 10, level: quiet).isEmpty)
    }

    @Test func nonStopSpeechIsCutAtTheMaximumLength() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps, maxPieceSeconds: 20)
        let pieces = feed(&s, seconds: 25, level: loud)
        #expect(pieces.count == 1)
        #expect(pieces[0].count <= 20 * bps)
        #expect(pieces[0].count >= 18 * bps)
        #expect(s.pendingHasSpeech)
    }

    @Test func finishDropsTrailingSilenceAfterEarlierPieces() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        _ = feed(&s, seconds: 6, level: loud)
        _ = feed(&s, seconds: 2, level: quiet)
        #expect(s.piecesCut == 1)
        #expect(s.finish(minBytes: bps / 4) == nil)
    }

    @Test func finishSendsTheTailWhenItHasSpeech() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        _ = feed(&s, seconds: 6, level: loud)
        _ = feed(&s, seconds: 1, level: quiet)
        _ = feed(&s, seconds: 2, level: loud)
        let tail = s.finish(minBytes: bps / 4)
        #expect(tail != nil)
        #expect(s.pending.isEmpty)
    }

    @Test func finishSendsEverythingWhenSpeechWasNeverDetected() {
        // A quiet voice the detector misses must still be transcribed.
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        _ = feed(&s, seconds: 3, level: quiet)
        #expect(s.finish(minBytes: bps / 4)?.count == 3 * bps)
    }

    @Test func finishSkipsATooShortTake() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        _ = feed(&s, seconds: 0.1, level: loud)
        #expect(s.finish(minBytes: bps / 4) == nil)
    }

    @Test func piecesAndTailAddUpToTheWholeTake() {
        var s = FlowTakeSegmenter(bytesPerSecond: bps)
        var pieces: [Data] = []
        pieces += feed(&s, seconds: 7, level: loud)
        pieces += feed(&s, seconds: 0.6, level: quiet)
        pieces += feed(&s, seconds: 22, level: loud)
        pieces += feed(&s, seconds: 0.3, level: quiet)
        if let tail = s.finish(minBytes: 0) { pieces.append(tail) }
        #expect(pieces.reduce(0) { $0 + $1.count } == Int(29.9 * Double(bps)))
        #expect(pieces.allSatisfy { $0.count % 2 == 0 })
    }

    @Test func loudnessMapsSilenceToZeroAndFullScaleToOne() {
        #expect(FlowTakeSegmenter.loudness(of: Data(count: 640)) == 0)
        var full = Data()
        for i in 0..<320 {
            var v = Int16(i.isMultiple(of: 2) ? 32_767 : -32_767).littleEndian
            full.append(Data(bytes: &v, count: 2))
        }
        #expect(FlowTakeSegmenter.loudness(of: full) == 1)
        // About −40 dBFS RMS lands in the middle of the range.
        var mid = Data()
        for i in 0..<320 {
            var v = Int16(i.isMultiple(of: 2) ? 328 : -328).littleEndian
            mid.append(Data(bytes: &v, count: 2))
        }
        let level = FlowTakeSegmenter.loudness(of: mid)
        #expect(level > 0.3 && level < 0.45)
    }
}
