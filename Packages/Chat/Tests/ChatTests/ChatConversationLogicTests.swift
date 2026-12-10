import Foundation
import Networking
import Testing
@testable import Chat

@Suite struct ChatStreamErrorMappingTests {
    @Test func aDroppedConnectionIsNotBeingOffline() {
        #expect(ChatClient.error(for: URLError(.networkConnectionLost)) as? ChatStreamError == .connectionLost)
        #expect(ChatStreamError.connectionLost.userMessage == "Connection lost. Try again.")
        #expect(ChatClient.error(for: URLError(.notConnectedToInternet)) as? APIError == .offline)
        #expect(ChatClient.error(for: URLError(.timedOut)) as? APIError == .transport("timed out"))
    }
}

@Suite struct ChatRetryBodyTests {
    func homeBody(conversationId: String?) -> ChatConversation.TurnBody {
        .home(ChatConversation.HomeRequest(
            message: "What did we decide?", parts: nil, conversationId: conversationId,
            history: [.init(role: "user", content: "hi")], selection: nil, providerContext: nil, timezone: "Asia/Dubai"
        ))
    }

    @Test func aRetryJoinsTheConversationTheFirstAttemptStarted() throws {
        guard case .home(let request) = homeBody(conversationId: nil).continuing("conv_1") else {
            Issue.record("expected a home body")
            return
        }
        #expect(request.conversationId == "conv_1")
        #expect(request.message == "What did we decide?")
        #expect(request.history?.count == 1)
        #expect(request.timezone == "Asia/Dubai")
    }

    @Test func withoutAConversationTheBodyIsUnchanged() {
        guard case .home(let request) = homeBody(conversationId: "conv_0").continuing(nil) else {
            Issue.record("expected a home body")
            return
        }
        #expect(request.conversationId == "conv_0")
    }

    @Test func meetingBodiesHaveNoConversation() {
        let body = ChatConversation.TurnBody.meeting(.init(question: "q", context: nil, parts: nil))
        guard case .meeting(let request) = body.continuing("conv_1") else {
            Issue.record("expected a meeting body")
            return
        }
        #expect(request.question == "q")
    }
}

@Suite struct ChatRecoveryTests {
    func user(_ text: String) -> ChatMessage { ChatMessage(role: .user, text: text) }
    func answer(_ text: String) -> ChatMessage { ChatMessage(role: .assistant, text: text) }

    @Test func theServersFinishedAnswerReplacesTheCutOffOne() {
        var cut = answer("Half an")
        cut.error = ChatStreamError.connectionLost.userMessage
        let local = [user("Q1"), answer("A1"), user("Q2"), cut]
        let stored = [user("Q1"), answer("A1"), user("Q2"), answer("The full answer.")]
        #expect(ChatConversation.recovered(local: local, stored: stored) == stored)
    }

    @Test func aStoredCopyWithoutTheLatestAnswerIsIgnored() {
        let local = [user("Q1"), answer("A1"), user("Q2"), answer("")]
        #expect(ChatConversation.recovered(local: local, stored: [user("Q1"), answer("A1")]) == nil)
        #expect(ChatConversation.recovered(local: local, stored: [user("Q1"), answer("A1"), user("Q2")]) == nil)
        #expect(ChatConversation.recovered(local: local, stored: [user("Q1"), answer("A1"), user("Q2"), answer("  ")]) == nil)
        #expect(ChatConversation.recovered(local: [], stored: [answer("x")]) == nil)
    }

    @Test func transcriptsCompareByRoleTextAndErrorNotIds() {
        let a = [user("Q"), answer("A")]
        let b = [ChatMessage(id: "x", role: .user, text: "Q"), ChatMessage(id: "y", role: .assistant, text: "A")]
        var errored = answer("A")
        errored.error = "Connection lost"
        #expect(ChatConversation.sameTranscript(a, b))
        #expect(!ChatConversation.sameTranscript(a, [user("Q"), errored]))
        #expect(!ChatConversation.sameTranscript(a, [user("Q"), answer("B")]))
        #expect(!ChatConversation.sameTranscript(a, [user("Q")]))
    }
}

final class ChatStubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (Int, Data)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(host: String, handler: @escaping Handler) { lock.withLock { handlers[host] = handler } }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChatStubProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = self.request.url?.host ?? ""
        guard let handler = Self.lock.withLock({ Self.handlers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        var request = self.request
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            stream.close()
            request.httpBody = data
        }
        let (status, data) = handler(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class BodyLog: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [[String: Any]] = []
    func append(_ body: [String: Any]) { lock.withLock { bodies.append(body) } }
    var all: [[String: Any]] { lock.withLock { bodies } }
}

@MainActor
@Suite struct ChatTurnTests {
    @Test func reasoningIsCoalescedAndARetryKeepsTheConversation() async throws {
        let host = "c\(UUID().uuidString.prefix(8).lowercased()).test"
        let bodies = BodyLog()
        ChatStubProtocol.register(host: host) { request in
            bodies.append((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:])
            let events = [
                #"{"type":"conversation_id","conversationId":"conv_1"}"#,
                #"{"type":"reasoning","content":"Look"}"#,
                #"{"type":"reasoning","content":"ing up"}"#,
                #"{"type":"chunk","content":"Half"}"#,
            ]
            return (200, Data(events.map { "data: \($0)\n\n" }.joined().utf8))
        }
        let base = URL(string: "https://\(host)")!
        let client = ChatClient(baseURL: base, session: ChatStubProtocol.session(), tokenProvider: { "t" })
        let conversation = ChatConversation(scope: .home, client: client, api: ChatAPI(client: APIClient(baseURL: base, tokenProvider: { "t" })))

        conversation.send("What did we decide?")
        while conversation.isStreaming { try await Task.sleep(for: .milliseconds(20)) }
        let answer = try #require(conversation.messages.last)
        #expect(answer.reasoning == "Looking up")
        #expect(answer.text == "Half")
        #expect(answer.error == ChatStreamError.interrupted.userMessage)
        #expect(conversation.conversationId == "conv_1")
        #expect(conversation.canRetry)

        conversation.retry()
        while conversation.isStreaming { try await Task.sleep(for: .milliseconds(20)) }
        #expect(bodies.all.count == 2)
        #expect(bodies.all.first?["conversationId"] == nil)
        #expect(bodies.all.last?["conversationId"] as? String == "conv_1")
        #expect(conversation.messages.filter { $0.role == .user }.count == 1)
    }
}
