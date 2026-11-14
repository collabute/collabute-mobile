import Foundation
@testable import Auth

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(host: String, handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        guard let handler = Self.lock.withLock({ Self.handlers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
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
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func record(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
    func count(_ value: String) -> Int { all.filter { $0 == value }.count }
}

final class MemoryTokenStore: AuthTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: AuthTokens?
    private var user: AuthUser?
    private var locked = false

    init(tokens: AuthTokens? = nil, user: AuthUser? = nil, locked: Bool = false) {
        self.tokens = tokens
        self.user = user
        self.locked = locked
    }

    func unlock() { lock.withLock { locked = false } }
    var storedTokens: AuthTokens? { lock.withLock { tokens } }
    var storedUser: AuthUser? { lock.withLock { user } }

    func readTokens() throws(TokenStoreError) -> AuthTokens? {
        let (isLocked, value) = lock.withLock { (locked, tokens) }
        if isLocked { throw .unavailable }
        return value
    }
    func saveTokens(_ tokens: AuthTokens) throws { lock.withLock { self.tokens = tokens } }
    func loadUser() -> AuthUser? { lock.withLock { locked ? nil : user } }
    func saveUser(_ user: AuthUser) throws { lock.withLock { self.user = user } }
    func clear() { lock.withLock { tokens = nil; user = nil } }
}

func jwt(iat: TimeInterval?, exp: TimeInterval?, salt: String = "") -> String {
    var claims: [String: Any] = ["sub": "user_1", "salt": salt]
    if let iat { claims["iat"] = iat }
    if let exp { claims["exp"] = exp }
    func b64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let header = b64(Data(#"{"alg":"RS256","typ":"JWT"}"#.utf8))
    let payload = b64(try! JSONSerialization.data(withJSONObject: claims))
    return "\(header).\(payload).sig"
}

func freshToken(_ salt: String) -> String {
    let now = Date().timeIntervalSince1970
    return jwt(iat: now, exp: now + 900, salt: salt)
}

func uniqueHost() -> String { "a\(UUID().uuidString.prefix(8).lowercased()).test" }

let alice = AuthUser(id: "user_alice", email: "alice@example.com", organizationId: "org_1")

func userJSON(_ user: AuthUser) -> String {
    #"{"id":"\#(user.id)","email":"\#(user.email)","organizationId":"\#(user.organizationId ?? "")","image":null,"timezone":"Asia/Dubai"}"#
}

@MainActor
func eventually(_ timeout: Duration = .seconds(3), _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}
