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
        /// Listening: the last few voice levels (0…1, oldest first), so the
        /// island's bars move with the voice.
        public var levels: [Double]?
        /// Done, but iOS kept a background app off the clipboard: the island
        /// offers a Copy button.
        public var needsCopy: Bool?

        public init(phase: Phase, text: String, startedAt: Date, levels: [Double]? = nil, needsCopy: Bool? = nil) {
            self.phase = phase
            self.text = text
            self.startedAt = startedAt
            self.levels = levels
            self.needsCopy = needsCopy
        }
    }

    /// "flow" (dictation) or "obvee" (the voice agent).
    public var agent: String

    public init(agent: String = "flow") {
        self.agent = agent
    }

    public var isObvee: Bool { agent == "obvee" }
}
