import Foundation
import Testing
@testable import Flow
@testable import FlowCore

struct FlowTranscriptAccumulatorTests {
    @Test func deltasCommitAndAPartialIsThePendingTail() {
        var t = FlowTranscriptAccumulator()
        t.partial("hello wor", id: "a")
        #expect(t.text == "hello wor")
        t.delta("hello ", id: "a")
        #expect(t.text == "hello wor")
        t.partial("world and", id: "a")
        #expect(t.text == "hello world and")
    }

    @Test func aFinalReplacesCommittedAndPendingWords() {
        var t = FlowTranscriptAccumulator()
        t.delta("helo ", id: "a")
        t.partial("wrld", id: "a")
        t.final("Hello, world.", id: "a")
        #expect(t.text == "Hello, world.")
        t.partial("ignored after final", id: "a")
        #expect(t.text == "Hello, world.")
    }

    @Test func segmentsKeepTheOrderTheyFirstAppeared() {
        var t = FlowTranscriptAccumulator()
        t.partial("second", id: "b")
        t.final("first", id: "a")
        t.final("Second.", id: "b")
        #expect(t.text == "Second. first")
    }

    @Test func whitespaceIsCollapsed() {
        var t = FlowTranscriptAccumulator()
        t.delta("  one   two ", id: nil)
        t.final("three\n", id: "x")
        #expect(t.text == "one two three")
    }
}

struct FlowCleanSegmentsTests {
    @Test func shortTextIsOneSegment() {
        #expect(FlowAPI.segments("Just a note.") == ["Just a note."])
    }

    @Test func longTextSplitsAtSentencesUnderTheLimit() {
        let sentence = String(repeating: "word ", count: 50).trimmingCharacters(in: .whitespaces) + "."
        let text = Array(repeating: sentence, count: 6).joined(separator: " ")
        let pieces = FlowAPI.segments(text)
        #expect(pieces.count > 1)
        #expect(pieces.allSatisfy { $0.count <= FlowAPI.maxSegmentChars })
        #expect(pieces.joined(separator: " ").split(separator: " ") == text.split(separator: " "))
    }

    @Test func aSentenceLongerThanTheLimitSplitsAtSpaces() {
        let text = String(repeating: "abcdefghi ", count: 200).trimmingCharacters(in: .whitespaces)
        let pieces = FlowAPI.segments(text)
        #expect(pieces.allSatisfy { $0.count <= FlowAPI.maxSegmentChars })
        #expect(pieces.joined(separator: " ") == text)
    }
}

struct FlowAutoStopTests {
    @Test func quietAfterWordsStopsSooner() {
        #expect(!FlowAutoStop.shouldStop(quietFor: 2.4, heard: "hello"))
        #expect(FlowAutoStop.shouldStop(quietFor: 2.5, heard: "hello"))
        #expect(!FlowAutoStop.shouldStop(quietFor: 7.9, heard: "  "))
        #expect(FlowAutoStop.shouldStop(quietFor: 8, heard: ""))
    }
}

struct FlowSpareTokenTests {
    private final class Mints: @unchecked Sendable {
        private let lock = NSLock()
        private var _count = 0
        var failNext = false
        var count: Int { lock.withLock { _count } }
        func next() throws -> FlowAPI.VoiceToken {
            try lock.withLock {
                _count += 1
                if failNext { failNext = false; throw URLError(.notConnectedToInternet) }
                return FlowAPI.VoiceToken(token: "t\(_count)", url: nil, model: "m")
            }
        }
    }

    @Test func aWarmSpareIsUsedAndReplaced() async throws {
        let mints = Mints()
        let tokens = FlowSpareToken(mint: { try mints.next() })
        await tokens.warm()
        let first = try await tokens.take()
        #expect(first.token == "t1")
        let second = try await tokens.take()
        #expect(second.token == "t2")
    }

    @Test func aStaleSpareIsNeverUsed() async throws {
        let mints = Mints()
        let tokens = FlowSpareToken(maxAge: 0, mint: { try mints.next() })
        await tokens.warm()
        _ = try? await Task.sleep(for: .milliseconds(50))
        let token = try await tokens.take()
        #expect(token.token == "t2")
    }

    @Test func aFailedSpareFallsBackToAFreshMint() async throws {
        let mints = Mints()
        mints.failNext = true
        let tokens = FlowSpareToken(mint: { try mints.next() })
        await tokens.warm()
        let token = try await tokens.take()
        #expect(token.token == "t2")
    }

    @Test func clearingDropsTheSpare() async throws {
        let mints = Mints()
        let tokens = FlowSpareToken(mint: { try mints.next() })
        await tokens.warm()
        _ = try? await Task.sleep(for: .milliseconds(50))
        await tokens.clear()
        let token = try await tokens.take()
        #expect(token.token != "t1")
    }

    @Test func theSocketURLFallsBackToTheGatewayAddress() {
        let token = FlowAPI.VoiceToken(token: "x", url: nil, model: "provider/model")
        #expect(token.webSocketURL?.absoluteString == "wss://ai-gateway.vercel.sh/v4/ai/transcription-model?ai-model-id=provider/model")
        let given = FlowAPI.VoiceToken(token: "x", url: "wss://example.collabute.ai/s", model: "m")
        #expect(given.webSocketURL?.host == "example.collabute.ai")
    }

    @Test func makeWAVWritesValidRIFFHeaderFor16kMonoPCM() {
        let pcm = Data(repeating: 0x12, count: 320)
        let wav = FlowAPI.makeWAV(pcm16BitMono: pcm, sampleRate: 16_000)
        #expect(wav.count == 44 + 320)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav.subdata(in: 8..<12), as: UTF8.self) == "WAVE")
        #expect(String(decoding: wav.subdata(in: 12..<16), as: UTF8.self) == "fmt ")
        #expect(String(decoding: wav.subdata(in: 36..<40), as: UTF8.self) == "data")
        let sampleRate = wav.subdata(in: 24..<28).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let dataSize = wav.subdata(in: 40..<44).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        #expect(sampleRate == 16_000)
        #expect(dataSize == 320)
        #expect(wav.suffix(320) == pcm)
    }

    @Test func muLawMatchesG711ReferenceValues() {
        #expect(FlowAPI.muLaw(0) == 0xFF)
        #expect(FlowAPI.muLaw(Int16.max) == 0x80)
        #expect(FlowAPI.muLaw(Int16.min) == 0x00)
        #expect(FlowAPI.muLaw(-1) == 0x7F)
        #expect(FlowAPI.muLaw(1_000) == 0xCE)
        #expect(FlowAPI.muLaw(-1_000) == 0x4E)
    }

    @Test func muLawWAVHalvesTheBytesWithAValidHeader() {
        var pcm = Data()
        for i in 0..<161 { // odd count: the data chunk gets a pad byte
            var v = Int16(truncatingIfNeeded: i * 200).littleEndian
            pcm.append(Data(bytes: &v, count: 2))
        }
        let wav = FlowAPI.makeMuLawWAV(pcm16BitMono: pcm, sampleRate: 16_000)
        func u16(_ at: Int) -> UInt16 { wav.subdata(in: at..<at + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self).littleEndian } }
        func u32(_ at: Int) -> UInt32 { wav.subdata(in: at..<at + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian } }
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(Int(u32(4)) == wav.count - 8)
        #expect(String(decoding: wav.subdata(in: 8..<12), as: UTF8.self) == "WAVE")
        #expect(u16(20) == 7) // WAVE_FORMAT_MULAW
        #expect(u32(24) == 16_000)
        #expect(u16(34) == 8)
        #expect(String(decoding: wav.subdata(in: 38..<42), as: UTF8.self) == "fact")
        #expect(u32(46) == 161)
        #expect(String(decoding: wav.subdata(in: 50..<54), as: UTF8.self) == "data")
        #expect(u32(54) == 161)
        #expect(wav.count == 58 + 161 + 1)
        #expect(wav[58] == FlowAPI.muLaw(0))
    }
}
