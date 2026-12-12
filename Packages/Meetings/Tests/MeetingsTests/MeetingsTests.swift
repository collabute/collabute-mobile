import Audio
import Foundation
import SwiftUI
import Testing
@testable import Meetings
@testable import MeetingsCore

private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(T.self, from: Data(json.utf8))
}

private func segment(_ fields: [String: Any]) throws -> TranscriptSegmentResponse {
    var all: [String: Any] = ["text": "Hello", "startTime": 0, "endTime": 1]
    all.merge(fields) { _, new in new }
    let data = try JSONSerialization.data(withJSONObject: all)
    return try JSONDecoder().decode(TranscriptSegmentResponse.self, from: data)
}

private func participant(id: String, name: String, matchedUserId: String? = nil, email: String? = nil) throws -> MeetingParticipant {
    var fields: [String: Any] = ["id": id, "displayName": name]
    if let matchedUserId { fields["matchedUserId"] = matchedUserId }
    if let email { fields["email"] = email }
    let data = try JSONSerialization.data(withJSONObject: fields)
    return try JSONDecoder().decode(MeetingParticipant.self, from: data)
}

@Suite("Transcript decoding")
struct TranscriptDecodingTests {
    /// The shape meeting-service getTranscription returns: segments carry no
    /// id, and empty optional fields are left out.
    @Test func decodesEveryFieldTheServiceSends() throws {
        let transcript = try decode("""
        {"id":"t1","meetingId":"m1","fullText":"Hello there","language":"en","confidence":0.92,
         "wordCount":2,"durationSeconds":61.5,
         "segments":[
          {"text":"Hello","startTime":1731500000,"endTime":1731500001,"speakerLabel":"me","confidence":0.9},
          {"text":"there","startTime":1731500000,"endTime":1731500002,"speakerLabel":"them-0",
           "speakerId":"p2","speakerDisplayName":"Dana"}
         ]}
        """, as: MeetingTranscriptResponse.self)

        #expect(transcript.id == "t1")
        #expect(transcript.meetingId == "m1")
        #expect(transcript.fullText == "Hello there")
        #expect(transcript.language == "en")
        #expect(transcript.confidence == 0.92)
        #expect(transcript.wordCount == 2)
        #expect(transcript.durationSeconds == 61.5)

        let first = try #require(transcript.segments.first)
        #expect(first.text == "Hello")
        #expect(first.startTime == 1731500000)
        #expect(first.endTime == 1731500001)
        #expect(first.speakerLabel == "me")
        #expect(first.speakerId == nil)
        #expect(first.speakerDisplayName == nil)
        #expect(first.confidence == 0.9)

        let second = transcript.segments[1]
        #expect(second.speakerLabel == "them-0")
        #expect(second.speakerId == "p2")
        #expect(second.speakerDisplayName == "Dana")
        #expect(second.confidence == nil)
    }

    @Test func missingIdsBecomeTheLinePosition() throws {
        let transcript = try decode("""
        {"meetingId":"m1","fullText":"","segments":[
          {"text":"a","startTime":5,"endTime":6},
          {"text":"b","startTime":5,"endTime":6},
          {"text":"c","startTime":5,"endTime":6}
        ]}
        """, as: MeetingTranscriptResponse.self)
        #expect(transcript.segments.map(\.id) == ["seg-0", "seg-1", "seg-2"])
    }

    @Test func repeatedIdsAreMadeUnique() throws {
        let transcript = try decode("""
        {"meetingId":"m1","fullText":"","segments":[
          {"id":"x","text":"a","startTime":0,"endTime":1},
          {"id":"x","text":"b","startTime":1,"endTime":2},
          {"id":"","text":"c","startTime":2,"endTime":3}
        ]}
        """, as: MeetingTranscriptResponse.self)
        let ids = transcript.segments.map(\.id)
        #expect(ids == ["x", "seg-1-x", "seg-2"])
        #expect(Set(ids).count == ids.count)
    }

    /// Lines keep the server's order (sequence_number) even when their start
    /// times run backwards.
    @Test func keepsServerOrder() throws {
        let transcript = try decode("""
        {"meetingId":"m1","fullText":"","segments":[
          {"text":"third heard first","startTime":30,"endTime":31},
          {"text":"then this","startTime":10,"endTime":11},
          {"text":"and this","startTime":20,"endTime":21}
        ]}
        """, as: MeetingTranscriptResponse.self)
        #expect(transcript.segments.map(\.text) == ["third heard first", "then this", "and this"])
    }

    @Test func toleratesNullsAndMissingFields() throws {
        let transcript = try decode("""
        {"meetingId":"m1","fullText":null,"durationSeconds":null,"confidence":null,"segments":[
          {"text":null,"startTime":4,"speakerLabel":null}
        ]}
        """, as: MeetingTranscriptResponse.self)
        #expect(transcript.fullText == "")
        #expect(transcript.durationSeconds == nil)
        let line = try #require(transcript.segments.first)
        #expect(line.text == "")
        #expect(line.endTime == 4)
        #expect(line.speakerLabel == nil)
    }

    @Test func noSegmentsDecodesEmpty() throws {
        let transcript = try decode(#"{"meetingId":"m1","fullText":"x"}"#, as: MeetingTranscriptResponse.self)
        #expect(transcript.segments.isEmpty)
    }
}

@Suite("Speaker labels")
@MainActor
struct SpeakerLabelTests {
    let speakers = TranscriptSpeakers(participants: [], currentUserFirstName: "Behrooz")

    @Test func displayNameWins() throws {
        let line = try segment(["speakerLabel": "them-0", "speakerDisplayName": "  Dana  "])
        #expect(speakers.label(for: line) == "Dana")
    }

    @Test func blankDisplayNameFallsThrough() throws {
        let line = try segment(["speakerLabel": "them-1", "speakerDisplayName": "  "])
        #expect(speakers.label(for: line) == "Speaker 2")
    }

    @Test func matchedParticipantByUserIdOrId() throws {
        let withParticipants = TranscriptSpeakers(
            participants: [
                try participant(id: "p1", name: "Ana", matchedUserId: "u1"),
                try participant(id: "p2", name: "Ben"),
                try participant(id: "p3", name: "Cy"),
            ],
            currentUserFirstName: nil
        )
        #expect(withParticipants.label(for: try segment(["speakerId": "u1", "speakerLabel": "them-0"])) == "Ana")
        #expect(withParticipants.label(for: try segment(["speakerId": "p2", "speakerLabel": "them-1"])) == "Ben")
        #expect(withParticipants.label(for: try segment(["speakerId": "nobody", "speakerLabel": "them-4"])) == "Speaker 5")
    }

    @Test func meIsTheUser() throws {
        #expect(speakers.label(for: try segment(["speakerLabel": "me"])) == "Behrooz")
        let anonymous = TranscriptSpeakers(participants: [], currentUserFirstName: nil)
        #expect(anonymous.label(for: try segment(["speakerLabel": "me"])) == "You")
    }

    @Test(arguments: [("them-0", "Speaker 1"), ("them-1", "Speaker 2"), ("them-9", "Speaker 10"), ("them-x", "Speaker")])
    func themNumbering(label: String, expected: String) throws {
        #expect(speakers.label(for: try segment(["speakerLabel": label])) == expected)
    }

    @Test func roomLinesHaveNoLabel() throws {
        #expect(speakers.label(for: try segment(["speakerLabel": "room"])) == nil)
    }

    @Test func unknownOrMissingIsSpeaker() throws {
        #expect(speakers.label(for: try segment([:])) == "Speaker")
        #expect(speakers.label(for: try segment(["speakerLabel": ""])) == "Speaker")
        #expect(speakers.label(for: try segment(["speakerLabel": "unknown"])) == "Speaker")
    }

    /// Desktop's saved transcript view (resolveSavedSpeakerLabel) shows any
    /// other label as it is.
    @Test func otherLabelsPassThrough() throws {
        #expect(speakers.label(for: try segment(["speakerLabel": "Front desk"])) == "Front desk")
    }

    @Test func twoPersonMeetingNamesTheOutsidePerson() throws {
        let twoPeople = TranscriptSpeakers(
            participants: [
                try participant(id: "p1", name: "Behrooz Evans", matchedUserId: "u1"),
                try participant(id: "p2", name: "Guest Person"),
            ],
            currentUserFirstName: "Behrooz"
        )
        #expect(twoPeople.label(for: try segment(["speakerLabel": "them-0"])) == "Guest Person")
        #expect(twoPeople.label(for: try segment(["speakerLabel": "me"])) == "Behrooz")
    }

    @Test func blocksMergeOneSpeakerAndDropEmptyLines() throws {
        let lines = [
            try segment(["id": "1", "text": "Hi", "speakerLabel": "them-0"]),
            try segment(["id": "2", "text": "   ", "speakerLabel": "them-1"]),
            try segment(["id": "3", "text": "there", "speakerLabel": "them-0"]),
            try segment(["id": "4", "text": "Hello", "speakerLabel": "me"]),
            try segment(["id": "5", "text": "", "speakerLabel": "me"]),
            try segment(["id": "6", "text": "again\n  friend", "speakerLabel": "them-0"]),
        ]
        let blocks = speakers.blocks(lines)
        #expect(blocks.map(\.label) == ["Speaker 1", "Behrooz", "Speaker 1"])
        #expect(blocks.map(\.text) == ["Hi there", "Hello", "again friend"])
        #expect(blocks[0].segmentIds == ["1", "3"])
        #expect(blocks[1].isSelf)
    }
}

@Suite("API requests")
struct MeetingsAPIQueryTests {
    @Test(arguments: [
        ("R&D", "q=R%26D"),
        ("C++", "q=C%2B%2B"),
        ("a=b c", "q=a%3Db%20c"),
        ("café", "q=caf%C3%A9"),
    ])
    func searchTermsAreFormSafe(term: String, expected: String) {
        #expect(MeetingsAPI.query([("q", term)]) == expected)
    }

    @Test func joinsItems() {
        #expect(MeetingsAPI.query([("q", "x"), ("limit", "20")]) == "q=x&limit=20")
    }
}

@Suite("Calendar events")
struct CalendarEventTests {
    @Test func nullTitleAndAttendeesDecode() throws {
        let event = try decode("""
        {"id":"e1","title":null,"startTime":"2026-11-14T10:00:00Z","endTime":"2026-11-14T10:30:00Z",
         "meetingUrl":null,"attendees":null}
        """, as: CalendarEvent.self)
        #expect(event.title == "")
        #expect(event.attendees.isEmpty)
        #expect(event.isDismissed == false)
        #expect(event.joinURL == nil)
    }

    @Test func joinURLIsWebOnly() throws {
        let web = try decode("""
        {"id":"e1","title":"Sync","startTime":"2026-11-14T10:00:00Z","meetingUrl":"https://meet.example.com/abc"}
        """, as: CalendarEvent.self)
        #expect(web.joinURL?.host() == "meet.example.com")
        #expect(web.endTime == web.startTime)

        let script = try decode("""
        {"id":"e2","title":"Sync","startTime":"2026-11-14T10:00:00Z","meetingUrl":"javascript:alert(1)"}
        """, as: CalendarEvent.self)
        #expect(script.joinURL == nil)
    }
}

@Suite("Meeting list")
@MainActor
struct MeetingListMergeTests {
    private func item(_ id: String, minutesAgo: Double) -> MeetingListItem {
        MeetingListItem.processingPlaceholder(id: id, startedAt: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60))
    }

    @Test func freshFirstPageDropsDeletedRows() {
        let existing = [item("live", minutesAgo: 1), item("a", minutesAgo: 10), item("b", minutesAgo: 20)]
        let firstPage = [item("a", minutesAgo: 10), item("b", minutesAgo: 20)]
        let merged = MeetingsStore.merging(firstPage: firstPage, into: existing, hasMore: false)
        #expect(merged.map(\.id) == ["a", "b"])
    }

    @Test func olderPagesStayWhenThereIsMore() {
        let existing = [item("live", minutesAgo: 1), item("a", minutesAgo: 10), item("old", minutesAgo: 500)]
        let firstPage = [item("a", minutesAgo: 10)]
        let merged = MeetingsStore.merging(firstPage: firstPage, into: existing, hasMore: true)
        #expect(merged.map(\.id) == ["a", "old"])
    }

    @Test func appendingSkipsRowsAlreadyShown() {
        let existing = [item("a", minutesAgo: 1), item("b", minutesAgo: 2)]
        let next = [item("b", minutesAgo: 2), item("c", minutesAgo: 3)]
        #expect(MeetingsStore.appending(next, to: existing).map(\.id) == ["a", "b", "c"])
    }
}

@Suite("Recording delivery")
struct RecordingDeliveryTests {
    @Test func aDropHoldsAudioUntilTheBufferOverflows() {
        #expect(RecordingSession.delivery(connection: .reconnecting(attempt: 2), isGivenUp: false, lostSeconds: 0) == .reconnecting)
        #expect(RecordingSession.delivery(connection: .disconnected, isGivenUp: false, lostSeconds: 0) == .reconnecting)
        #expect(RecordingSession.delivery(connection: .reconnecting(attempt: 9), isGivenUp: false, lostSeconds: 12.5) == .losingAudio(lostSeconds: 12.5))
        #expect(RecordingSession.delivery(connection: .disconnected, isGivenUp: false, lostSeconds: 0.5) == .losingAudio(lostSeconds: 0.5))
    }

    @Test func otherStates() {
        #expect(RecordingSession.delivery(connection: .connected, isGivenUp: false, lostSeconds: 30) == .live)
        #expect(RecordingSession.delivery(connection: .connecting, isGivenUp: false, lostSeconds: 0) == .connecting)
        #expect(RecordingSession.delivery(connection: .failed("x"), isGivenUp: false, lostSeconds: 0) == .notSaving)
        #expect(RecordingSession.delivery(connection: .reconnecting(attempt: 1), isGivenUp: true, lostSeconds: 40) == .notSaving)
    }
}

@Suite("Refresh timing")
struct RefreshTimingTests {
    @Test func listIsStaleAfterThirtySecondsOrWhenNeverLoaded() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(MeetingsStore.isStale(lastLoadedAt: nil, now: now))
        #expect(!MeetingsStore.isStale(lastLoadedAt: now.addingTimeInterval(-10), now: now))
        #expect(!MeetingsStore.isStale(lastLoadedAt: now.addingTimeInterval(-30), now: now))
        #expect(MeetingsStore.isStale(lastLoadedAt: now.addingTimeInterval(-31), now: now))
    }

    @Test func briefPollBacksOffAndKeepsGoingWhileProcessing() {
        let delays = (0..<60).map { MeetingDetailStore.briefPollDelay(attempt: $0, isProcessing: true) }
        #expect(delays[0] == .seconds(1))
        #expect(delays[19] == .seconds(1))
        #expect(delays[20] == .seconds(5))
        #expect(delays[43] == .seconds(5))
        #expect(delays[44] == .seconds(15))
        #expect(MeetingDetailStore.briefPollDelay(attempt: 5_000, isProcessing: true) == .seconds(15))
        let firstThreeMinutes = delays.prefix(44).compactMap { $0 }.reduce(Duration.zero, +)
        #expect(firstThreeMinutes == .seconds(140))
    }

    @Test func briefPollStopsForAFinishedMeetingWithoutABrief() {
        #expect(MeetingDetailStore.briefPollDelay(attempt: 43, isProcessing: false) == .seconds(5))
        #expect(MeetingDetailStore.briefPollDelay(attempt: 44, isProcessing: false) == nil)
    }
}

@Suite("Time passing")
@MainActor
struct TimePassingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func scheduled(_ id: String, startsIn minutes: Double) -> MeetingListItem {
        let start = now.addingTimeInterval(minutes * 60)
        return MeetingListItem(
            id: id, title: id, source: .manual, status: .scheduled,
            scheduledStart: start, actualStart: nil, actualEnd: nil, createdAt: start,
            participantCount: 0, taskCount: 0, hasTranscription: false,
            mode: .standard, participantsPreview: nil, viewerAccess: nil
        )
    }

    @Test func aMeetingLeavesUpNextOnceItIsPast() {
        let items = [scheduled("soon", startsIn: 5), scheduled("later", startsIn: 60)]
        let before = MeetingsStore.summarize(items, now: now, calendar: .current)
        #expect(before.groups.map(\.label) == ["Up next"])
        let after = MeetingsStore.summarize(items, now: now.addingTimeInterval(10 * 60), calendar: .current)
        #expect(after.groups.map(\.label) == ["Up next", "Recent"])
        #expect(after.groups[0].items.map(\.id) == ["later"])
        #expect(after.groups[1].items.map(\.id) == ["soon"])
    }

    @Test func relativeLabelsCountDown() {
        let start = now.addingTimeInterval(5 * 60)
        #expect(MeetingRowView.relative(to: start, now: now) == "in 5m")
        #expect(MeetingRowView.relative(to: start, now: now.addingTimeInterval(4 * 60)) == "in 1m")
        #expect(MeetingRowView.relative(to: start, now: now.addingTimeInterval(6 * 60)) == nil)
        #expect(TodayMeetingsView.until(start, now: now) == "in 5m")
        #expect(TodayMeetingsView.until(start, now: now.addingTimeInterval(5 * 60)) == nil)
    }

    @Test func happeningNowFollowsTheClock() {
        let event = CalendarEvent(id: "e", title: "Sync", startTime: now, endTime: now.addingTimeInterval(1800), meetingUrl: nil)
        #expect(!event.isHappening(at: now.addingTimeInterval(-60)))
        #expect(event.isHappening(at: now.addingTimeInterval(60)))
        #expect(!event.isHappening(at: now.addingTimeInterval(1800)))
    }
}

@Suite("Recording haptics")
struct RecordingFeedbackTests {
    @Test func startPauseStopAndFailureAreFelt() {
        #expect(RecordingScreen.feedback(from: .preparing, to: .recording) == .start)
        #expect(RecordingScreen.feedback(from: .paused, to: .recording) == .start)
        #expect(RecordingScreen.feedback(from: .recording, to: .paused) == .impact(weight: .medium))
        #expect(RecordingScreen.feedback(from: .recording, to: .stopping) == .stop)
        #expect(RecordingScreen.feedback(from: .preparing, to: .failed(message: "x")) == .error)
    }

    @Test func quietTransitions() {
        #expect(RecordingScreen.feedback(from: .idle, to: .preparing) == nil)
        #expect(RecordingScreen.feedback(from: .paused, to: .paused) == nil)
        #expect(RecordingScreen.feedback(from: .failed(message: "x"), to: .stopping) == nil)
        #expect(RecordingScreen.feedback(from: .stopping, to: .finished(meetingId: "m")) == nil)
        #expect(RecordingScreen.feedback(from: .stopping, to: .idle) == nil)
    }
}
