import Foundation
import SocketIO
import Starscream
import Testing
import Networking
@testable import Realtime

@Suite struct EventDecodingTests {
    @Test func inboxNotificationToleratesAdditiveFields() throws {
        let payload: [String: Any] = [
            "id": "n1", "title": "Prep ready", "type": "meeting_prep", "category": "meetings",
            "description": NSNull(), "sourceType": "MEETING", "sourceId": "m1", "actionUrl": NSNull(),
            "read": false, "createdAt": "2026-11-14T09:00:00.123Z", "metadata": ["k": 1],
        ]
        guard case .inboxNotification(let n)? = RealtimeEventDecoder.decode(event: WireEvents.inboxNotification, payload: payload) else {
            Issue.record("expected inbox notification"); return
        }
        #expect(n.id == "n1")
        #expect(n.description == nil)
        #expect(n.sourceType == "MEETING")
        let expected = try Date("2026-11-14T09:00:00Z", strategy: .iso8601).addingTimeInterval(0.123)
        #expect(abs(n.createdAt.timeIntervalSince(expected)) < 0.001)
    }

    @Test func datesWithoutFractionalSecondsDecode() {
        let payload: [String: Any] = ["id": "n1", "title": "t", "type": "x", "createdAt": "2026-11-14T09:00:00Z"]
        #expect(RealtimeEventDecoder.decode(event: WireEvents.inboxNotification, payload: payload) != nil)
    }

    @Test func payloadsMissingRequiredFieldsAreDropped() {
        #expect(RealtimeEventDecoder.decode(event: WireEvents.inboxNotification, payload: ["title": "no id", "type": "x", "createdAt": "2026-11-14T09:00:00Z"]) == nil)
        #expect(RealtimeEventDecoder.decode(event: WireEvents.inboxNotification, payload: ["id": "", "title": "t", "type": "x", "createdAt": "2026-11-14T09:00:00Z"]) == nil)
        #expect(RealtimeEventDecoder.decode(event: WireEvents.meetingOverviewDelta, payload: ["meetingId": "m", "sequence": "1", "text": "x"]) == nil)
        #expect(RealtimeEventDecoder.decode(event: WireEvents.calendarReminder, payload: "not a dict") == nil)
        #expect(RealtimeEventDecoder.decode(event: "meeting:mode-changed", payload: ["meetingId": "m"]) == nil)
    }

    @Test func numbersFromJSONDecode() {
        let delta = RealtimeEventDecoder.decode(event: WireEvents.meetingOverviewDelta, payload: ["meetingId": "m", "sequence": NSNumber(value: 3), "text": "hi"])
        #expect(delta == .meetingOverviewDelta(.init(meetingId: "m", sequence: 3, text: "hi")))
        let reminder = RealtimeEventDecoder.decode(event: WireEvents.calendarReminder, payload: [
            "eventId": "e1", "title": "Standup", "minutesUntil": 10.0, "meetingUrl": NSNull(), "reminderType": "10min",
        ])
        #expect(reminder == .calendarReminder(eventId: "e1", title: "Standup", minutesUntil: 10, meetingUrl: nil))
    }

    @Test func taskExtractedMatchesTheMeetingServiceShape() {
        let payload: [String: Any] = ["meetingId": "m1", "task": [
            "id": "t1", "title": "Send deck", "assigneeId": NSNull(), "assigneeName": NSNull(), "priority": "high", "confidence": 0.9,
        ]]
        #expect(RealtimeEventDecoder.decode(event: WireEvents.taskExtracted, payload: payload)
            == .taskExtracted(meetingId: "m1", taskId: "t1", title: "Send deck", assigneeName: nil, priority: "high"))
    }
}

@Suite struct TapTargetTests {
    @Test func validIdsRoute() {
        #expect(TapTarget.from(userInfo: ["meetingId": "3f2c1a9e-2b7d-4a51-9c3e-8a1f0d6e7b42", "type": "inbox"]) == .meeting(id: "3f2c1a9e-2b7d-4a51-9c3e-8a1f0d6e7b42"))
        #expect(TapTarget.from(userInfo: ["taskId": "task_1"]) == .task(id: "task_1"))
        #expect(TapTarget.from(userInfo: ["url": "https://collabute.ai/x"]) == .url(URL(string: "https://collabute.ai/x")!))
    }

    @Test(arguments: [
        ["meetingId": "../../api/users/me"],
        ["meetingId": "m1?x=1"],
        ["taskId": "a/b"],
        ["url": "javascript:alert(1)"],
        ["url": "collabute-mobile://auth/callback?error=x"],
        ["url": "file:///etc/passwd"],
        ["url": "https://user:pw@evil.example/"],
        ["url": "http://collabute.ai"],
        [:],
    ] as [[String: String]])
    func hostilePayloadsFallBackToTheInbox(_ userInfo: [String: String]) {
        #expect(TapTarget.from(userInfo: userInfo) == .inbox)
    }

    @Test func nonStringIdsAreIgnored() {
        #expect(TapTarget.from(userInfo: ["meetingId": 42]) == .inbox)
    }

    @Test func recordEventIsSanitized() {
        let target = TapTarget.from(userInfo: [
            "recordEventId": "evt_1", "recordEventTitle": String(repeating: "x", count: 500),
            "recordEventStart": 1_800_000_000.0, "recordEventEnd": 1_700_000_000.0,
            "recordEventUrl": "zoommtg://join?x",
        ], action: TapTarget.recordAction)
        guard case let .recordEvent(id, title, start, end, url) = target else { Issue.record("expected recordEvent"); return }
        #expect(id == "evt_1")
        #expect(title.count == 200)
        #expect(end >= start)
        #expect(url == nil)
    }

    /// The reminder says "Tap Record": opening it must not start a recording.
    @Test(arguments: [nil, "com.apple.UNNotificationDefaultActionIdentifier", "SOMETHING_ELSE"] as [String?])
    func onlyTheRecordButtonRecords(action: String?) {
        let reminder: [String: Any] = ["type": "meeting_upcoming", "recordEventId": "evt_1", "recordEventTitle": "Standup"]
        #expect(TapTarget.from(userInfo: reminder, action: action) == .home)
        guard case .recordEvent(let id, let title, _, _, _) = TapTarget.from(userInfo: reminder, action: TapTarget.recordAction) else {
            Issue.record("expected recordEvent"); return
        }
        #expect(id == "evt_1")
        #expect(title == "Standup")
    }

    @Test(arguments: [TapTarget.home, .none, .inbox, .meeting(id: "m1"), .task(id: "t1"), .url(URL(string: "https://collabute.ai/x")!)])
    func appGeneratedTargetsRoundTrip(_ target: TapTarget) {
        #expect(TapTarget.from(userInfo: target.notificationUserInfo) == target)
    }

    @Test func recordingAlertsDoNotNavigateAway() {
        #expect(TapTarget.from(userInfo: ["target": "recording"]) == .none)
        #expect(TapTarget.from(userInfo: ["target": "none"]) == .none)
    }

    @MainActor @Test func inboxSourceTypesFromTheGatewayRoute() {
        func item(_ sourceType: String?, _ sourceId: String?, _ actionUrl: String? = nil) -> InboxNotification {
            InboxNotification(id: "n", title: "t", description: nil, type: "x", sourceType: sourceType,
                              sourceId: sourceId, actionUrl: actionUrl, read: false, createdAt: .now)
        }
        #expect(CBNotificationCenter.tapTarget(for: item("MEETING", "m1")) == .meeting(id: "m1"))
        #expect(CBNotificationCenter.tapTarget(for: item("EXTERNAL_TASK", "t1")) == .task(id: "t1"))
        #expect(CBNotificationCenter.tapTarget(for: item("AGENT", "x", "https://collabute.ai/a")) == .url(URL(string: "https://collabute.ai/a")!))
        #expect(CBNotificationCenter.tapTarget(for: item("MEETING", "../x")) == .inbox)
        #expect(CBNotificationCenter.tapTarget(for: item("SYSTEM", nil, "/app/path")) == .inbox)
    }

    /// A cold-launch tap waits for the app shell, which opens the latest one.
    @MainActor @Test func aTapWaitsUntilTheAppShellOpensIt() {
        let center = CBNotificationCenter()
        center.navigate(to: .meeting(id: "m1"))
        #expect(center.pendingTap == .meeting(id: "m1"))
        center.navigate(to: .inbox)
        #expect(center.pendingTap == .inbox)
        center.clearAll()
        #expect(center.pendingTap == .inbox)
    }
}

@Suite struct NotificationPrefsTests {
    @Test func everyAppGeneratedTypeHonorsItsToggle() {
        let off = NotificationPrefs(upcoming: false, autojoin: false, summary: false, mention: false, assigned: false, due: false, quietEnabled: false)
        for type in ["meeting_upcoming", "calendar_reminder", "meeting_ready", "meeting_failed", "meeting_share_ready", "mention", "task_assigned"] {
            #expect(off.isMuted(type: type), "\(type) should be muted")
        }
        #expect(!off.isMuted(type: "inbox"))
        #expect(!NotificationPrefs().isMuted(type: "calendar_reminder"))
    }

    @Test func quietHoursWrapPastMidnight() {
        let prefs = NotificationPrefs(quietEnabled: true, quietStartMinutes: 22 * 60, quietEndMinutes: 7 * 60)
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: .now)
        #expect(prefs.isQuietHour(day.addingTimeInterval(23 * 3600)))
        #expect(prefs.isQuietHour(day.addingTimeInterval(6 * 3600)))
        #expect(!prefs.isQuietHour(day.addingTimeInterval(12 * 3600)))
    }
}

@MainActor
@Suite struct RealtimeClientTests {
    @Test func configEvaluatesServerTrust() {
        var headers: [String: String]?
        var reconnects: Bool?
        var websocketsOnly = false
        var customEngine: Bool?
        var callbackQueue: String?
        var systemTrust = false
        for option in RealtimeEventsClient.socketConfig(token: "abc") {
            switch option {
            case .extraHeaders(let value): headers = value
            case .reconnects(let value): reconnects = value
            case .forceWebsockets(let value): websocketsOnly = value
            case .useCustomEngine(let enabled): customEngine = enabled
            case .handleQueue(let queue): callbackQueue = queue.label
            case .security(let pinner): systemTrust = pinner is FoundationSecurity
            default: break
            }
        }
        #expect(headers == ["Authorization": "Bearer abc"])
        #expect(reconnects == false)
        #expect(websocketsOnly)
        #expect(callbackQueue == DispatchQueue.main.label)
        // A nil pinner accepts any certificate. URLSession ignores this pinner
        // and drops connection errors, so the custom engine has to stay on.
        #expect(customEngine != false)
        #expect(systemTrust)
    }

    @Test func reconnectBackoffGrowsWithJitterAndIsCapped() {
        #expect(RealtimeEventsClient.reconnectDelay(attempt: 1, random: 0) == .milliseconds(500))
        #expect(RealtimeEventsClient.reconnectDelay(attempt: 1, random: 1) == .milliseconds(1000))
        #expect(RealtimeEventsClient.reconnectDelay(attempt: 4, random: 0) == .milliseconds(4000))
        #expect(RealtimeEventsClient.reconnectDelay(attempt: 20, random: 1) == .seconds(30))
        #expect(RealtimeEventsClient.reconnectDelay(attempt: 20, random: 0) == .seconds(15))
    }

    @Test func noSessionMeansNoSocket() async {
        let client = RealtimeEventsClient(wsBaseURL: URL(string: "http://127.0.0.1:9")!, tokenProvider: { nil })
        await client.connect()
        #expect(client.state == .failed("Not authenticated"))
        client.disconnect()
        #expect(client.state == .disconnected)
    }

    @Test func aFailedConnectionReconnectsWithAFreshTokenUntilDisconnected() async {
        let tokens = Counter()
        let client = RealtimeEventsClient(wsBaseURL: URL(string: "http://127.0.0.1:9")!, tokenProvider: {
            tokens.increment()
            return "token-\(tokens.count)"
        })
        await client.connect()
        #expect(await eventually { if case .reconnecting = client.state { return true } else { return false } })
        #expect(await eventually { tokens.count >= 2 })
        await client.connect()
        client.disconnect()
        #expect(client.state == .disconnected)
        let after = tokens.count
        try? await Task.sleep(for: .seconds(2))
        #expect(tokens.count == after)
        #expect(client.state == .disconnected)
    }

    @Test func streamsSurviveDisconnects() async {
        let client = RealtimeEventsClient(wsBaseURL: URL(string: "http://127.0.0.1:9")!, tokenProvider: { nil })
        let stream = client.events()
        client.disconnect()
        let consumer = Task { for await _ in stream { return true }; return false }
        try? await Task.sleep(for: .milliseconds(100))
        consumer.cancel()
        #expect(await consumer.value == false)
    }
}

@MainActor
@Suite struct InboxStoreTests {
    nonisolated func item(_ id: String, read: Bool = false) -> String {
        #"{"id":"\#(id)","title":"t","description":null,"type":"x","category":null,"sourceType":"SYSTEM","sourceId":null,"actionUrl":null,"read":\#(read),"createdAt":"2026-11-14T09:00:00.000Z","metadata":{}}"#
    }

    func store(_ handler: @escaping StubURLProtocol.Handler) -> InboxStore {
        let host = uniqueHost()
        StubURLProtocol.register(host: host, handler: handler)
        return InboxStore(client: APIClient(baseURL: URL(string: "https://\(host)")!, session: StubURLProtocol.session(), tokenProvider: { "t" }))
    }

    @Test func failedChangesRollBack() async {
        let inbox = store { req in
            switch (req.httpMethod, req.url!.path) {
            case ("GET", "/api/inbox"): return (200, Data(#"{"notifications":[\#(self.item("a")),\#(self.item("b"))]}"#.utf8))
            case ("GET", "/api/inbox/unread-count"): return (200, Data(#"{"count":2}"#.utf8))
            default: return (500, Data())
            }
        }
        await inbox.load()
        #expect(inbox.items.map(\.id) == ["a", "b"])
        #expect(inbox.unreadCount == 2)

        await inbox.markRead(inbox.items[0])
        #expect(inbox.items[0].read == false)
        #expect(inbox.unreadCount == 2)

        await inbox.markAllRead()
        #expect(inbox.items.allSatisfy { !$0.read })

        await inbox.delete(inbox.items[1])
        #expect(inbox.items.map(\.id) == ["a", "b"])
        #expect(inbox.unreadCount == 2)
    }

    @Test func deleteSucceedsOnNoContent() async {
        let inbox = store { req in
            switch (req.httpMethod, req.url!.path) {
            case ("GET", "/api/inbox"): return (200, Data(#"{"notifications":[\#(self.item("a"))]}"#.utf8))
            case ("GET", "/api/inbox/unread-count"): return (200, Data(#"{"count":1}"#.utf8))
            case ("DELETE", "/api/inbox/a"): return (204, Data())
            default: return (500, Data())
            }
        }
        await inbox.load()
        await inbox.delete(inbox.items[0])
        #expect(inbox.items.isEmpty)
        #expect(inbox.unreadCount == 0)
        #expect(inbox.error == nil)
    }

    @Test func offlineWithNothingCachedSaysSo() async {
        let inbox = store { _ in throw URLError(.notConnectedToInternet) }
        await inbox.load()
        #expect(inbox.error == APIError.offline.userMessage)
        inbox.reset()
        #expect(inbox.error == nil && inbox.items.isEmpty && inbox.unreadCount == 0)
    }
}
