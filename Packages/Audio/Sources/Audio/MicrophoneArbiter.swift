import Foundation

/// One microphone, three users: a meeting recording, Flow dictation and the
/// Obvee voice agent. Exactly one holds it at a time, decided here, so the
/// shared `AVAudioSession` is configured and torn down by one owner only.
///
/// - A meeting recording is never interrupted, by Flow, Obvee or a second
///   recording; they're refused while it runs.
/// - A meeting recording takes the microphone from Flow or Obvee.
/// - Flow and Obvee take it from each other (the latest press wins).
@MainActor
public final class MicrophoneArbiter {
    public enum Owner: String, Sendable {
        case meeting, flow, obvee

        public var displayName: String {
            switch self {
            case .meeting: return "a meeting recording"
            case .flow: return "Flow"
            case .obvee: return "Obvee"
            }
        }
    }

    public struct Busy: LocalizedError, Sendable {
        public let holder: Owner
        public var errorDescription: String? {
            "The microphone is in use by \(holder.displayName). Stop it first."
        }
    }

    public struct Lease: Hashable, Sendable {
        public let owner: Owner
        let id: UUID
    }

    enum Decision: Equatable {
        case grant
        case preempt(Owner)
        case refuse(Owner)
    }

    public static let shared = MicrophoneArbiter()

    private var holder: (lease: Lease, release: @MainActor () -> Void)?

    public init() {}

    public var currentOwner: Owner? { holder?.lease.owner }

    static func decide(holder: Owner?, newcomer: Owner) -> Decision {
        guard let holder else { return .grant }
        if holder == .meeting { return .refuse(holder) }
        return .preempt(holder)
    }

    /// Takes the microphone for `owner`. A holder that gives way has its
    /// `onPreempt` run first, which must stop its capture before returning.
    public func acquire(_ owner: Owner, onPreempt: @escaping @MainActor () -> Void) throws(Busy) -> Lease {
        switch Self.decide(holder: holder?.lease.owner, newcomer: owner) {
        case .refuse(let current):
            throw Busy(holder: current)
        case .preempt:
            let previous = holder
            holder = nil
            previous?.release()
        case .grant:
            break
        }
        let lease = Lease(owner: owner, id: UUID())
        holder = (lease, onPreempt)
        return lease
    }

    /// Gives the microphone back. A lease already taken over is ignored.
    public func release(_ lease: Lease?) {
        guard let lease, holder?.lease == lease else { return }
        holder = nil
    }
}

/// The one recording that may be starting, running or stopping, app-wide:
/// two quick taps (or two entry points) must never create two meetings.
@MainActor
public final class RecordingSlot {
    public static let shared = RecordingSlot()
    private weak var owner: AnyObject?

    public init() {}

    /// True when `candidate` holds the slot (it was free, or already its).
    public func claim(_ candidate: AnyObject) -> Bool {
        if let owner, owner !== candidate { return false }
        owner = candidate
        return true
    }

    public func release(_ candidate: AnyObject) {
        if owner === candidate { owner = nil }
    }

    public func isHeld(by candidate: AnyObject) -> Bool { owner === candidate }

    /// A recording is starting, running or stopping somewhere in the app.
    public var isOccupied: Bool { owner != nil }
}
