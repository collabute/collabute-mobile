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
}
