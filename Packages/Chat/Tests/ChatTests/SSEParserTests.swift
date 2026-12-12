import Foundation
import Networking
import Testing
@testable import Chat

@Suite struct SSEParserTests {
    private func events(_ chunks: [String]) -> [String] {
        var parser = SSEParser()
        var out: [String] = []
        for chunk in chunks { out += parser.feed(Array(chunk.utf8)) }
        if let last = parser.finish() { out.append(last) }
        return out
    }

    @Test func dispatchesOnBlankLineAcrossArbitraryChunks() {
        let stream = "data: {\"type\":\"chunk\",\"content\":\"Hel\"}\n\ndata: {\"type\":\"done\"}\n\n"
        let whole = events([stream])
        // Every split point gives the same events.
        for split in 1..<stream.utf8.count {
            let bytes = Array(stream.utf8)
            let parts = [String(decoding: bytes[..<split], as: UTF8.self), String(decoding: bytes[split...], as: UTF8.self)]
            #expect(events(parts) == whole)
        }
        #expect(whole == ["{\"type\":\"chunk\",\"content\":\"Hel\"}", "{\"type\":\"done\"}"])
    }

    @Test func multibyteCharacterSplitBetweenChunksArrivesIntact() {
        var parser = SSEParser()
        let bytes = Array("data: {\"content\":\"سلام 👋\"}\n\n".utf8)
        var out: [String] = []
        for byte in bytes { if let e = parser.feed(byte) { out.append(e) } }
        #expect(out == ["{\"content\":\"سلام 👋\"}"])
    }

    @Test func ignoresKeepaliveCommentsAndOtherFields() {
        let out = events([": keepalive\n\n", "event: message\nid: 7\nretry: 100\ndata: a\n\n"])
        #expect(out == ["a"])
    }

    @Test func joinsMultiLineDataWithNewlines() {
        #expect(events(["data: one\ndata: two\ndata:three\n\n"]) == ["one\ntwo\nthree"])
    }

    @Test func acceptsCRLFAndBareCRLineEndings() {
        #expect(events(["data: a\r\n\r\ndata: b\r\rdata: c\n\n"]) == ["a", "b", "c"])
        // A CRLF split between chunks is still one line ending.
        #expect(events(["data: a\r", "\n\r", "\n"]) == ["a"])
    }

    @Test func flushesALastEventWithoutItsBlankLine() {
        #expect(events(["data: tail"]) == ["tail"])
        #expect(events(["data: tail\n"]) == ["tail"])
    }

    @Test func dropsOverlongLinesWithoutStalling() {
        var parser = SSEParser()
        let long = [UInt8](repeating: UInt8(ascii: "x"), count: SSEParser.maxLineBytes + 10)
        _ = parser.feed(Array("data: ".utf8) + long + [0x0A])
        #expect(parser.feed(Array("data: ok\n\n".utf8)) == ["ok"])
    }
}

@Suite struct ChatEventDecoderTests {
    @Test func skipsUndecodablePayloadsAndKeepsGoing() {
        var decoder = ChatEventDecoder()
        #expect(decoder.decode("not json") == nil)
        #expect(decoder.decode("{\"content\":\"no type\"}") == nil)
        let chunk = decoder.decode("{\"type\":\"chunk\",\"content\":\"Hi\"}")
        #expect(chunk?.content == "Hi")
        #expect(decoder.skipped == 2)
        #expect(!decoder.sawTerminal)
    }

    @Test func doneAndErrorAreTerminal() {
        var decoder = ChatEventDecoder()
        #expect(decoder.decode("{\"type\":\"step\",\"step\":{\"id\":\"s\",\"label\":\"Searching the web\",\"status\":\"started\"}}")?.isTerminal == false)
        #expect(decoder.decode("{\"type\":\"error\",\"error\":\"Nope\"}")?.isTerminal == true)
        #expect(decoder.sawTerminal)
    }

    @Test func decodesToolEventsWithFreeFormResults() throws {
        var decoder = ChatEventDecoder()
        let decodedCall = decoder.decode("{\"type\":\"tool_call\",\"toolCall\":{\"id\":\"t1\",\"name\":\"webSearch\",\"arguments\":{\"query\":\"x\"}}}")
        let call = try #require(decodedCall)
        #expect(call.toolCall?.name == "webSearch")
        let decodedResult = decoder.decode("{\"type\":\"tool_result\",\"toolResult\":{\"id\":\"t1\",\"name\":\"webSearch\",\"result\":{\"type\":\"web_search_results\",\"results\":[{\"title\":\"A\",\"url\":\"https://a.example\",\"score\":0.9}]}}}")
        let result = try #require(decodedResult)
        #expect(result.toolResult?.result?["type"]?.string == "web_search_results")
        #expect(result.toolResult?.result?["results"]?.array?.first?["title"]?.string == "A")
    }

    @Test func streamErrorsMapToUserMessages() {
        #expect(ChatClient.error(forStatus: 401) == .unauthorized)
        #expect(ChatClient.error(forStatus: 404) == .notFound)
        #expect(ChatClient.error(for: URLError(.notConnectedToInternet)) as? APIError == .offline)
        #expect(ChatConversation.message(for: ChatStreamError.interrupted) == "The answer was cut off. Try again.")
    }
}
