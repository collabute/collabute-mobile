import Foundation
import Networking

/// How a meeting whose end call failed gets ended later (desktop
/// `recording.ts` retryEndMeeting): waits of 15 s up to 10 min, about half an
/// hour in all, stopping on a 4xx that retrying can't fix.
public enum MeetingEndRetry {
    public static let delays: [Duration] = [15, 30, 60, 120, 300, 600, 600].map { .seconds($0) }
    /// The first end call, at stop.
    public static let firstCallDeadline: Duration = .seconds(10)
    /// Each retry.
    public static let retryDeadline: Duration = .seconds(15)

    public struct TimedOut: Error, Sendable {}

    /// False when the server already ended the meeting or never will
    /// (gone, forbidden, invalid). Unauthorized, timeouts, rate limits,
    /// network and 5xx errors are worth another try.
    public static func shouldRetry(after error: Error) -> Bool {
        if error is TimedOut { return true }
        guard let api = error as? APIError else { return true }
        switch api {
        case .offline, .transport, .unauthorized, .rateLimited, .cancelled:
            return true
        case .server(let status, _):
            return status >= 500 || status == 408 || status == 429 || status == 401
        case .forbidden, .notFound, .invalidURL, .invalidParameter, .decoding:
            return false
        }
    }

    public enum Outcome: Equatable, Sendable {
        case ended
        /// Not retryable: the server already ended it, or never will.
        case dropped
        /// Out of retries; the next launch tries again.
        case gaveUp
    }

    /// Calls `attempt` after each wait in `delays` (plus one right away when
    /// `immediately`) until it succeeds or fails in a way retrying can't fix.
    public static func run(
        immediately: Bool,
        sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        attempt: @Sendable () async throws -> Void
    ) async -> Outcome {
        var waits = delays
        if immediately { waits.insert(.zero, at: 0) }
        for wait in waits {
            if wait > .zero { await sleep(wait) }
            do {
                try await attempt()
                return .ended
            } catch where !shouldRetry(after: error) {
                return .dropped
            } catch {
                continue
            }
        }
        return .gaveUp
    }

    /// Runs `operation`, failing with `TimedOut` if it hasn't finished by
    /// `deadline`; a timeout never looks like success.
    public static func withDeadline<T: Sendable>(
        _ deadline: Duration,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: deadline)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw TimedOut() }
            return first
        }
    }
}

/// Meetings owed an end call, per signed-in account, kept across launches
/// (desktop keeps the same list): a recording is added when capture starts
/// and removed once ended or discarded, so a recording cut short by the app
/// being killed is ended on the next launch.
public struct PendingMeetingEnds {
    public static let limit = 20
    private let key: String
    private let defaults: UserDefaults

    public init(account: String, defaults: UserDefaults = .standard) {
        self.key = "recording.pendingEnds.\(account)"
        self.defaults = defaults
    }

    public func load() -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    public func mark(_ meetingId: String, pending: Bool) {
        var ids = load().filter { $0 != meetingId }
        if pending { ids.append(meetingId) }
        defaults.set(Array(ids.suffix(Self.limit)), forKey: key)
    }
}
