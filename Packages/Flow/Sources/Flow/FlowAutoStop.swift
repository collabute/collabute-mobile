import Foundation

/// When a dictation started from the Action Button, Control Center or Siri
/// (or left in the background) stops by itself: 2.5 s of quiet once words
/// were heard, or 8 s with nothing heard at all.
enum FlowAutoStop {
    static let quietAfterSpeech: TimeInterval = 2.5
    static let quietBeforeSpeech: TimeInterval = 8

    static func shouldStop(quietFor quiet: TimeInterval, heard: String) -> Bool {
        let heardWords = !heard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return quiet >= (heardWords ? quietAfterSpeech : quietBeforeSpeech)
    }
}
