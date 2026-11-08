import ActivityKit
import Foundation

/// The Flow Live Activity: shown in the Dynamic Island and on the Lock Screen
/// while Flow listens, then briefly with the text that was copied.
public struct FlowActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public enum Phase: String, Codable, Hashable, Sendable {
            case listening
            case finishing
            case copied
            case failed
        }

        public var phase: Phase
        /// Listening: the tail of what was heard. Copied: the copied text.
        /// Failed: what went wrong.
        public var text: String
        public var startedAt: Date

        public init(phase: Phase, text: String, startedAt: Date) {
            self.phase = phase
            self.text = text
            self.startedAt = startedAt
        }
    }

    public init() {}
}
