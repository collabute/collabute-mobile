import Foundation
import SocketIO
import Observation
import Networking

/// Long-lived Socket.IO connection for user-scoped realtime events.
///
/// Separate from `AudioStreamClient` because the audio client only lives for
/// the duration of one recording — this one runs as long as the user is signed
/// in. Connects to `${CBEnvironment.wsURL}/ws` with `auth: { token }`. Server
/// automatically delivers events scoped to the authenticated user (inbox,
/// task updates, calendar reminders, etc).
///
/// Emits `RealtimeEvent` values via an `AsyncStream` for app-level fan-out.
@MainActor
@Observable
public final class RealtimeEventsClient {

    public enum ConnectionState: Equatable, Sendable {
        case disconnected, connecting, connected
        case reconnecting(attempt: Int)
        case failed(String)
    }

    public private(set) var state: ConnectionState = .disconnected

    private let wsBaseURL: URL
    private let tokenProvider: @Sendable () async -> String?

    private var manager: SocketManager?
    private var socket: SocketIOClient?
    private var continuation: AsyncStream<RealtimeEvent>.Continuation?
    @ObservationIgnored private let iso8601: ISO8601DateFormatter

    public init(
        wsBaseURL: URL = CBEnvironment.wsURL,
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.wsBaseURL = wsBaseURL
        self.tokenProvider = tokenProvider
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.iso8601 = formatter
    }

    // MARK: - Public API

    public func events() -> AsyncStream<RealtimeEvent> {
        AsyncStream { cont in
            self.continuation = cont
            cont.onTermination = { [weak self] _ in
                Task { @MainActor in self?.continuation = nil }
            }
        }
    }

    public func connect() async {
        guard state != .connected, state != .connecting else { return }
        guard let token = await tokenProvider() else {
            state = .failed("Not authenticated")
            return
        }
        state = .connecting

        let manager = SocketManager(
            socketURL: wsBaseURL,
            config: [
                .forceWebsockets(true),
                .reconnects(true),
                // Capped reconnects so a bad token doesn't turn into an
                // indefinite storm; user can retry from UI after 20.
                .reconnectAttempts(20),
                .reconnectWait(2),
                .reconnectWaitMax(30),
                .compress,
                .log(false),
            ]
        )
        self.manager = manager
        let socket = manager.socket(forNamespace: "/ws")
        self.socket = socket

        installHandlers(socket)
        // Meeting-service reads `handshake.auth.token`. forceWebsockets prevents
        // the polling fallback from putting this payload into a URL query.
        socket.connect(withPayload: ["token": token])

        socket.emit("user:subscribe", ["token": token])
    }

    public func disconnect() {
        socket?.disconnect()
        manager?.disconnect()
        socket = nil
        manager = nil
        state = .disconnected
    }

    // MARK: - Handlers

    private func installHandlers(_ socket: SocketIOClient) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            Task { @MainActor in self?.state = .connected }
        }
        socket.on(clientEvent: .disconnect) { [weak self] _, _ in
            Task { @MainActor in self?.state = .disconnected }
        }
        socket.on(clientEvent: .reconnectAttempt) { [weak self] data, _ in
            let attempt = (data.first as? Int) ?? 0
            Task { @MainActor in self?.state = .reconnecting(attempt: attempt) }
        }
        socket.on(clientEvent: .error) { [weak self] data, _ in
            let message = (data.first as? String) ?? "Socket error"
            Task { @MainActor in self?.state = .failed(message) }
        }

        // Payload handlers
        socket.on(WireEvents.inboxNotification)   { [weak self] data, _ in self?.handleInbox(data) }
        socket.on(WireEvents.meetingStatusChanged) { [weak self] data, _ in self?.handleMeetingStatus(data) }
        socket.on(WireEvents.meetingOverviewStarted) { [weak self] data, _ in self?.handleMeetingOverviewStarted(data) }
        socket.on(WireEvents.meetingOverviewDelta) { [weak self] data, _ in self?.handleMeetingOverviewDelta(data) }
        socket.on(WireEvents.meetingOverviewCompleted) { [weak self] data, _ in self?.handleMeetingOverviewCompleted(data) }
        socket.on(WireEvents.meetingOverviewFailed) { [weak self] data, _ in self?.handleMeetingOverviewFailed(data) }
        socket.on(WireEvents.meetingShareReady)   { [weak self] data, _ in self?.handleMeetingShare(data) }
        socket.on(WireEvents.taskUpdated)         { [weak self] data, _ in self?.handleTaskUpdated(data) }
        socket.on(WireEvents.taskExtracted)       { [weak self] data, _ in self?.handleTaskExtracted(data) }
        socket.on(WireEvents.suggestionReady)     { [weak self] data, _ in self?.handleSuggestion(data) }
        socket.on(WireEvents.calendarReminder)    { [weak self] data, _ in self?.handleCalendarReminder(data) }
    }

    // MARK: - Decoders (Socket.IO emits [String: Any] dicts)

    private func handleInbox(_ data: [Any]) {
        guard let dict = data.first as? [String: Any] else { return }
        guard
            let id = dict["id"] as? String,
            let title = dict["title"] as? String,
            let type = dict["type"] as? String,
            let createdAtStr = dict["createdAt"] as? String,
            let createdAt = iso8601.date(from: createdAtStr)
        else { return }
        let description = dict["description"] as? String
        let sourceType = dict["sourceType"] as? String
        let sourceId = dict["sourceId"] as? String
        let actionUrl = dict["actionUrl"] as? String
        let read = dict["read"] as? Bool ?? false
        let notification = InboxNotification(
            id: id, title: title, description: description, type: type,
            sourceType: sourceType, sourceId: sourceId, actionUrl: actionUrl,
            read: read, createdAt: createdAt
        )
        yield(.inboxNotification(notification))
    }

    private func handleMeetingStatus(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let title = dict["title"] as? String,
              let previous = dict["previousStatus"] as? String,
              let next = dict["newStatus"] as? String
        else { return }
        yield(.meetingStatusChanged(.init(
            meetingId: meetingId, title: title,
            previousStatus: previous, newStatus: next
        )))
    }

    private func handleMeetingOverviewStarted(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String
        else { return }
        yield(.meetingOverviewStarted(.init(meetingId: meetingId)))
    }

    private func handleMeetingOverviewDelta(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let sequence = dict["sequence"] as? Int,
              let text = dict["text"] as? String
        else { return }
        yield(.meetingOverviewDelta(.init(meetingId: meetingId, sequence: sequence, text: text)))
    }

    private func handleMeetingOverviewCompleted(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let title = dict["title"] as? String,
              let brief = dict["brief"] as? String,
              let aiModel = dict["aiModel"] as? String
        else { return }
        yield(.meetingOverviewCompleted(.init(
            meetingId: meetingId,
            title: title,
            brief: brief,
            aiModel: aiModel
        )))
    }

    private func handleMeetingOverviewFailed(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let message = dict["message"] as? String
        else { return }
        yield(.meetingOverviewFailed(.init(meetingId: meetingId, message: message)))
    }

    private func handleMeetingShare(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let title = dict["title"] as? String,
              let formatted = dict["formattedMessage"] as? String
        else { return }
        yield(.meetingShareReady(meetingId: meetingId, title: title, formattedMessage: formatted))
    }

    private func handleTaskUpdated(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let taskId = dict["taskId"] as? String,
              let status = dict["status"] as? String
        else { return }
        let updatedAt = (dict["updatedAt"] as? String).flatMap { iso8601.date(from: $0) }
        yield(.taskUpdated(taskId: taskId, status: status, updatedAt: updatedAt))
    }

    private func handleTaskExtracted(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let meetingId = dict["meetingId"] as? String,
              let task = dict["task"] as? [String: Any],
              let taskId = task["id"] as? String,
              let title = task["title"] as? String,
              let priority = task["priority"] as? String
        else { return }
        let assignee = task["assigneeName"] as? String
        yield(.taskExtracted(
            meetingId: meetingId, taskId: taskId, title: title,
            assigneeName: assignee, priority: priority
        ))
    }

    private func handleSuggestion(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let id = dict["id"] as? String,
              let contextType = dict["contextType"] as? String,
              let contextId = dict["contextId"] as? String,
              let preview = dict["preview"] as? String
        else { return }
        yield(.suggestionReady(id: id, contextType: contextType, contextId: contextId, preview: preview))
    }

    private func handleCalendarReminder(_ data: [Any]) {
        guard let dict = data.first as? [String: Any],
              let eventId = dict["eventId"] as? String,
              let title = dict["title"] as? String,
              let minutesUntil = dict["minutesUntil"] as? Int
        else { return }
        let meetingUrl = dict["meetingUrl"] as? String
        yield(.calendarReminder(eventId: eventId, title: title, minutesUntil: minutesUntil, meetingUrl: meetingUrl))
    }

    private func yield(_ event: RealtimeEvent) {
        continuation?.yield(event)
    }
}
