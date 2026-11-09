import AudioToolbox
import UIKit

/// Sound and touch cues, so Flow can be used without looking: the same short
/// tones iOS plays when recording begins and ends (Siri, Voice Memos), and a
/// tap when the text is on the clipboard. Haptics only reach the hand when the
/// app is in front; the tones work from the Action Button too.
@MainActor
enum FlowSounds {
    private static let beginRecording: SystemSoundID = 1113
    private static let endRecording: SystemSoundID = 1114

    static func begin() {
        AudioServicesPlaySystemSound(beginRecording)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func end() {
        AudioServicesPlaySystemSound(endRecording)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func copied() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func failed() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
