import ActivityKit
import Foundation

/// The Live Activity for Flow (dictation) and Obvee (the voice agent): shown in
/// the Dynamic Island and on the Lock Screen while either is running.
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

    /// "flow" (dictation) or "obvee" (the voice agent).
    public var agent: String

    public init(agent: String = "flow") {
        self.agent = agent
    }

    public var isObvee: Bool { agent == "obvee" }
}
