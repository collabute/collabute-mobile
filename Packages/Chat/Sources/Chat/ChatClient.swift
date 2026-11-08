import Foundation
import OSLog
import Networking

/// Streaming-only diagnostic logger. Lines tagged `[stream]` show one entry
/// per SSE line received from the wire — useful for verifying that the
/// backend is actually delivering chunks progressively versus buffering them
/// to the end. Filter Console with: `subsystem:com.collabute.mobile category:ChatStream`.
private let streamLog = Logger(subsystem: "com.collabute.mobile", category: "ChatStream")

public typealias ChatTokenProvider = @Sendable () async -> String?

/// Streams `POST /api/chat/stream` — SSE wire format, `data: {json}\n` lines.
///
/// Mirrors desktop `src/main/services/api/chat-client.ts`:
/// - One `POST` per user turn
/// - Request body includes `{ message, parts, meetingId?, conversationId?, retrieval }`
/// - Response is `text/event-stream`; each `data:` line is a JSON
///   `ChatStreamEvent` (chunk / done / error / tool_call / …)
/// - A delegate-backed `URLSessionDataTask` feeds raw chunks into a byte parser
///   as soon as `didReceive data` fires. This avoids the extra line buffering
///   we were seeing with `URLSession.bytes(for:).lines` on long SSE replies.
///
/// **Cancellation:** each call returns an `AsyncThrowingStream` — cancelling
/// the iterating `Task` cancels the underlying URL task via `onTermination`.
public final class ChatClient: Sendable {
    public enum Endpoint: Sendable, Hashable {
        case general
        case meeting(id: String)
        case task(id: String)

        var path: String {
            switch self {
            case .general:        return "/api/chat/stream"
            case .meeting:        return "/api/chat/stream"          // meetingId in body
            case .task(let id):
            // Validate taskId before interpolation to prevent path manipulation.
            let invalid = CharacterSet(charactersIn: "/\\?#%\t\n\r")
            guard id.rangeOfCharacter(from: invalid) == nil else {
                return "/api/tasks/invalid/ai/stream"
            }
            return "/api/tasks/\(id)/ai/stream"
            }
        }
    }

    private let baseURL: URL
    private let session: URLSession
    private let tokenProvider: ChatTokenProvider
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        baseURL: URL = CBEnvironment.apiURL,
        session: URLSession = .shared,
        tokenProvider: @escaping ChatTokenProvider
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    /// Stream a chat completion. Caller iterates the returned
    /// `AsyncThrowingStream<ChatStreamEvent, Error>`.
    public func stream(request: ChatRequest, to endpoint: Endpoint) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream<ChatStreamEvent, Error> { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish(throwing: CancellationError())
                    return
                }
                do {
                    try await self.performStream(
                        request: request,
                        endpoint: endpoint,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.normalizedStreamError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func normalizedStreamError(_ error: Error) -> Error {
        if error is CancellationError {
            return error
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return CancellationError()
            case .notConnectedToInternet,
                 .networkConnectionLost,
                 .cannotFindHost,
                 .cannotConnectToHost,
                 .dnsLookupFailed,
                 .timedOut,
                 .internationalRoamingOff,
                 .dataNotAllowed:
                return APIError.offline
            default:
                return APIError.transport(urlError.localizedDescription)
            }
        }
        return error
    }

    // MARK: - Private

    private func performStream(
        request: ChatRequest,
        endpoint: Endpoint,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        // Inject entity IDs appropriate for the endpoint.
        var body = request
        switch endpoint {
        case .general: break
        case .meeting(let id): body.meetingId = id
        case .task(let id): body.taskId = id
        }

        var urlReq = URLRequest(url: baseURL.appendingPathComponent(endpoint.path))
        urlReq.httpMethod = "POST"
        urlReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        urlReq.timeoutInterval = 300
        urlReq.networkServiceType = .responsiveData
        urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlReq.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        urlReq.setValue("keep-alive", forHTTPHeaderField: "Connection")
        // Force identity encoding so no proxy in the path tries to gzip the
        // SSE stream. Compression buffers small chunks until enough bytes
        // accumulate to deflate, which defeats incremental rendering.
        urlReq.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        if let token = await tokenProvider() {
            urlReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        urlReq.httpBody = try encoder.encode(body)

        let streamRequest = StreamingHTTPRequest(request: urlReq)
        defer { streamRequest.cancel() }
        let response = try await streamRequest.start()

        guard (200..<300).contains(response.statusCode) else {
            // Drain to get body for error message.
            var message = "HTTP \(response.statusCode)"
            var data = Data()
            for try await chunk in streamRequest.bytes { data.append(chunk) }
            if let s = String(data: data, encoding: .utf8), !s.isEmpty {
                message += ": " + s
            }
            if response.statusCode == 401 { throw APIError.unauthorized }
            throw APIError.server(status: response.statusCode, message: message)
        }

        // Iterate newline-delimited SSE lines from raw `didReceive data` chunks.
        // Backend emits one JSON event per `data:` line.
        let streamStart = Date()
        var lineIndex = 0
        var parser = SSELineParser()
        for try await chunk in streamRequest.bytes {
            if Task.isCancelled { break }

            for line in parser.append(chunk) {
                if try processSSELine(
                    line,
                    lineIndex: &lineIndex,
                    streamStart: streamStart,
                    continuation: continuation
                ) {
                    return
                }
            }
        }

        for line in parser.finish() {
            if try processSSELine(
                line,
                lineIndex: &lineIndex,
                streamStart: streamStart,
                continuation: continuation
            ) {
                return
            }
        }
    }

    private func processSSELine(
        _ line: String,
        lineIndex: inout Int,
        streamStart: Date,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) throws -> Bool {
        if line.isEmpty { return false }
        if line.hasPrefix(":") { return false }  // SSE comment / heartbeat
        guard line.hasPrefix("data:") else { return false }

        var payload = line.dropFirst(5)
        if payload.first == " " { payload = payload.dropFirst() }
        let jsonText = String(payload)

        lineIndex += 1
        let receivedLineIndex = lineIndex
        let elapsedMs = Int(Date().timeIntervalSince(streamStart) * 1000)
        guard let data = jsonText.data(using: .utf8) else { return false }
        let payloadBytes = data.count
        let eventType = (try? decoder.decode(ChatStreamWireEvent.self, from: data))?.type ?? "unknown"
        streamLog.debug("rx #\(receivedLineIndex, privacy: .public) +\(elapsedMs, privacy: .public)ms type=\(eventType, privacy: .public) bytes=\(payloadBytes, privacy: .public)")

        guard jsonText != "[DONE]",
              let wire = try? decoder.decode(ChatStreamWireEvent.self, from: data),
              let event = wire.toEvent()
        else { return false }

        continuation.yield(event)
        if case .done = event { return true }
        if case .error = event { return true }
        return false
    }
}

private struct SSELineParser {
    private var buffer = Data()

    mutating func append(_ chunk: Data) -> [String] {
        buffer.append(chunk)
        return drainLines(includeTrailingPartial: false)
    }

    mutating func finish() -> [String] {
        drainLines(includeTrailingPartial: true)
    }

    private mutating func drainLines(includeTrailingPartial: Bool) -> [String] {
        var lines: [String] = []

        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineRange = buffer.startIndex..<newlineIndex
            var lineData = Data(buffer[lineRange])
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            lines.append(String(data: lineData, encoding: .utf8) ?? "")
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
        }

        if includeTrailingPartial, !buffer.isEmpty {
            var lineData = buffer
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            lines.append(String(data: lineData, encoding: .utf8) ?? "")
            buffer.removeAll(keepingCapacity: true)
        }

        return lines
    }
}

private final class AsyncDataPipe: @unchecked Sendable {
    let stream: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let lock = NSLock()
    private var terminationHandler: (@Sendable () -> Void)?

    init() {
        var capturedContinuation: AsyncThrowingStream<Data, Error>.Continuation?
        stream = AsyncThrowingStream<Data, Error> { continuation in
            capturedContinuation = continuation
        }
        continuation = capturedContinuation!
        continuation.onTermination = { [weak self] _ in
            self?.runTerminationHandler()
        }
    }

    func setTerminationHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        terminationHandler = handler
        lock.unlock()
    }

    func yield(_ data: Data) {
        continuation.yield(data)
    }

    func finish(throwing error: Error? = nil) {
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }

    private func runTerminationHandler() {
        lock.lock()
        let handler = terminationHandler
        terminationHandler = nil
        lock.unlock()
        handler?()
    }
}

private final class StreamingHTTPRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let request: URLRequest
    private let dataPipe = AsyncDataPipe()
    private let lock = NSLock()
    private var responseContinuation: CheckedContinuation<HTTPURLResponse, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var didDeliverResponse = false
    private var didCancel = false

    var bytes: AsyncThrowingStream<Data, Error> { dataPipe.stream }

    init(request: URLRequest) {
        self.request = request
        super.init()
        dataPipe.setTerminationHandler { [weak self] in
            self?.cancel()
        }
    }

    func start() async throws -> HTTPURLResponse {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                responseContinuation = continuation
                lock.unlock()

                let configuration = URLSessionConfiguration.ephemeral
                configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                configuration.urlCache = nil
                configuration.timeoutIntervalForRequest = 300
                configuration.timeoutIntervalForResource = 300
                configuration.waitsForConnectivity = true
                configuration.httpAdditionalHeaders = [
                    "Accept": "text/event-stream",
                    "Accept-Encoding": "identity",
                    "Cache-Control": "no-cache",
                ]

                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let task = session.dataTask(with: request)

                lock.lock()
                self.session = session
                self.task = task
                lock.unlock()

                task.resume()
            }
        } onCancel: {
            cancel()
        }
    }

    func cancel() {
        lock.lock()
        if didCancel {
            lock.unlock()
            return
        }
        didCancel = true
        let task = task
        let session = session
        let responseContinuation = responseContinuation
        self.responseContinuation = nil
        lock.unlock()

        task?.cancel()
        session?.invalidateAndCancel()
        responseContinuation?.resume(throwing: CancellationError())
        dataPipe.finish(throwing: CancellationError())
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            resumeResponse(throwing: APIError.server(status: 0, message: "No HTTP response"))
            completionHandler(.cancel)
            return
        }

        resumeResponse(returning: http)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        dataPipe.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeResponse(throwing: error)
            dataPipe.finish(throwing: error)
        } else {
            dataPipe.finish()
        }
        session.finishTasksAndInvalidate()
    }

    private func resumeResponse(returning response: HTTPURLResponse) {
        lock.lock()
        guard !didDeliverResponse else {
            lock.unlock()
            return
        }
        didDeliverResponse = true
        let continuation = responseContinuation
        responseContinuation = nil
        lock.unlock()
        continuation?.resume(returning: response)
    }

    private func resumeResponse(throwing error: Error) {
        lock.lock()
        guard !didDeliverResponse else {
            lock.unlock()
            return
        }
        didDeliverResponse = true
        let continuation = responseContinuation
        responseContinuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}
