import Foundation
import Testing
@testable import Audio

struct LiveTranscriptTests {
    private func line(_ id: String, _ text: String, final: Bool, speaker: String = "them-1", meeting: String = "m", name: String? = nil) -> LiveTranscriptSegment {
        LiveTranscriptSegment(id: id, meetingId: meeting, text: text, speaker: speaker, startTime: 0, endTime: 1, confidence: 1, isFinal: final, source: "microphone", speakerDisplayName: name)
    }

    @Test func interimsUpdateTheirLineInPlace() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "hel", final: false))
        transcript.upsert(line("a", "hello the", final: false))
        transcript.upsert(line("b", "next", final: false))
        transcript.upsert(line("a", "hello there", final: true))
        #expect(transcript.lines.map(\.text) == ["hello there", "next"])
        #expect(transcript.lines.map(\.isFinal) == [true, false])
    }

    @Test func anEmptyFinalRemovesItsLine() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "uh", final: false))
        let changed = transcript.upsert(line("a", "  ", final: true))
        #expect(changed)
        #expect(transcript.lines.isEmpty)
    }

    @Test func anEmptyFinalForAnUnknownLineAddsNothing() {
        var transcript = LiveTranscript(meetingId: "m")
        let changed = transcript.upsert(line("a", "", final: true))
        #expect(!changed)
        #expect(transcript.lines.isEmpty)
    }

    @Test func aLateInterimNeverOverwritesTheFinal() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "settled words", final: true))
        let changed = transcript.upsert(line("a", "settled wor", final: false))
        #expect(!changed)
        #expect(transcript.lines.first?.text == "settled words")
        #expect(transcript.lines.first?.isFinal == true)
    }

    @Test func aCorrectedFinalReplacesTheEarlierFinal() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "first", final: true))
        transcript.upsert(line("a", "first, corrected", final: true))
        #expect(transcript.lines.map(\.text) == ["first, corrected"])
    }

    @Test func linesForAnotherMeetingAreIgnored() {
        var transcript = LiveTranscript(meetingId: "m")
        let changed = transcript.upsert(line("a", "hi", final: true, meeting: "other"))
        #expect(!changed)
        #expect(transcript.lines.isEmpty)
    }

    @Test func keepsOnlyTheNewestLines() {
        var transcript = LiveTranscript(meetingId: "m", maxLines: 2)
        for i in 0..<4 { transcript.upsert(line("\(i)", "line \(i)", final: true)) }
        #expect(transcript.lines.map(\.id) == ["2", "3"])
    }

    @Test func speakerNamesApplyToShownAndLaterLines() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "hi", final: true, speaker: "them-1"))
        transcript.upsert(line("b", "yo", final: true, speaker: "them-2"))
        let changed = transcript.apply(LiveSpeakerNames(meetingId: "m", names: ["them-1": "Dana"]))
        #expect(changed)
        #expect(transcript.lines.map(\.speakerDisplayName) == ["Dana", nil])
        transcript.upsert(line("c", "again", final: false, speaker: "them-1"))
        #expect(transcript.lines.last?.speakerDisplayName == "Dana")
    }

    @Test func aLineThatHasANameKeepsIt() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "hi", final: true, speaker: "them-1", name: "Sam"))
        transcript.apply(LiveSpeakerNames(meetingId: "m", names: ["them-1": "Dana"]))
        #expect(transcript.lines.first?.speakerDisplayName == "Sam")
        transcript.upsert(line("b", "first", final: true, speaker: "them-2"))
        transcript.apply(LiveSpeakerNames(meetingId: "m", names: ["them-2": "Lee"]))
        transcript.apply(LiveSpeakerNames(meetingId: "m", names: ["them-2": "Leo"]))
        #expect(transcript.lines.last?.speakerDisplayName == "Lee")
    }

    @Test func namesForAnotherMeetingAreIgnored() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "hi", final: true))
        let changed = transcript.apply(LiveSpeakerNames(meetingId: "other", names: ["them-1": "Dana"]))
        #expect(!changed)
        #expect(transcript.lines.first?.speakerDisplayName == nil)
        #expect(transcript.speakerNames.isEmpty)
    }

    @Test func blankNamesAreNotApplied() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "hi", final: true))
        let changed = transcript.apply(LiveSpeakerNames(meetingId: "m", names: ["them-1": "  "]))
        #expect(!changed)
    }

    @Test func onlySettledWordsCountAsSpeech() {
        var transcript = LiveTranscript(meetingId: "m")
        transcript.upsert(line("a", "noise", final: false))
        #expect(!transcript.hasFinalSpeech)
        transcript.upsert(line("a", "real words", final: true))
        #expect(transcript.hasFinalSpeech)
    }

    @MainActor
    @Test func decodesRealtimeTranscriptPayloads() {
        let payload: [String: Any] = [
            "id": "seg-1", "meetingId": "m", "text": "hi", "speaker": "them-1",
            "speakerDisplayName": "Dana", "startTime": NSNumber(value: 1), "endTime": NSNumber(value: 2.5),
            "confidence": NSNumber(value: 1), "isFinal": false, "source": "microphone",
        ]
        let segment = AudioStreamClient.decodeTranscript(payload)
        #expect(segment?.speakerDisplayName == "Dana")
        #expect(segment?.endTime == 2.5)
        #expect(segment?.isFinal == false)
        #expect(AudioStreamClient.decodeTranscript(["id": "x"]) == nil)
    }

    @MainActor
    @Test func decodesSpeakerNamesPayloads() {
        let event = AudioStreamClient.decodeSpeakerNames(["meetingId": "m", "names": ["them-1": "Dana", "them-2": 3]])
        #expect(event == LiveSpeakerNames(meetingId: "m", names: ["them-1": "Dana"]))
        #expect(AudioStreamClient.decodeSpeakerNames(["names": [:]]) == nil)
    }
}
