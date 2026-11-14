import Foundation
import Testing
@testable import Obvee

struct ObveeRealtimeURLTests {
    @Test func onlyWssToTheGatewayOrCollabute() {
        let allowed = ["wss://ai-gateway.vercel.sh/v1/realtime", "wss://collabute.ai/x", "wss://api.collabute.ai/x", "wss://collabute.com", "wss://a.b.collabute.com/x"]
        let refused = ["ws://ai-gateway.vercel.sh/x", "https://collabute.ai", "wss://collabute.ai.evil.com", "wss://evilcollabute.ai", "wss://example.com"]
        for url in allowed { #expect(ObveeAPI.isAllowedRealtime(URL(string: url)!), "\(url)") }
        for url in refused { #expect(!ObveeAPI.isAllowedRealtime(URL(string: url)!), "\(url)") }
    }
}

struct TurnEventParserTests {
    @Test func oneDataLineIsOneEvent() {
        var parser = TurnEventParser()
        let event = parser.feed(#"data: {"type":"answer","text":"Done","conversationId":"c1"}"#)
        #expect(event?.type == "answer")
        #expect(event?.conversationId == "c1")
    }

    @Test func multiLineDataIsJoinedUntilItDecodes() {
        var parser = TurnEventParser()
        #expect(parser.feed(#"data: {"type":"reply","#) == nil)
        let event = parser.feed(#"data: "spoken":"Send it?","confirmation":{"pendingId":"p1"}}"#)
        #expect(event?.type == "reply")
        #expect(event?.confirmation?.pendingId == "p1")
    }

    @Test func aBlankLineDropsAPartialEvent() {
        var parser = TurnEventParser()
        #expect(parser.feed(#"data: {"type":"rep"#) == nil)
        #expect(parser.feed("") == nil)
        #expect(parser.feed(#"data: {"type":"error","error":"x"}"#)?.type == "error")
    }

    @Test func otherLinesAreIgnored() {
        var parser = TurnEventParser()
        #expect(parser.feed("event: message") == nil)
        #expect(parser.feed(": keep-alive") == nil)
        #expect(parser.feed(#"data: {"type":"answer"}"#)?.type == "answer")
    }
}

@MainActor
struct ObveeToolsTests {
    @Test func declaresTheToolsTheSessionHandles() {
        let names = ObveeSession.tools.compactMap { $0["name"] as? String }
        #expect(Set(names) == ["ask_flow", "answer_flow", "cancel_request", "end_conversation"])
    }
}
