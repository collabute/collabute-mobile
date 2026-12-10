import Foundation

/// Keeps one transcription token minted ahead of time, like desktop's
/// `spare-token.ts`: tokens are single-use and expire after five minutes, so a
/// spare is minted right after each use and the next dictation starts without
/// a round trip to the gateway.
public actor FlowSpareToken {
    private let mint: @Sendable () async throws -> FlowAPI.VoiceToken
    private let maxAge: TimeInterval
    private var spare: (mintedAt: Date, task: Task<FlowAPI.VoiceToken, Error>)?

    public init(maxAge: TimeInterval = 4 * 60, mint: @escaping @Sendable () async throws -> FlowAPI.VoiceToken) {
        self.maxAge = maxAge
        self.mint = mint
    }

    /// A fresh spare if one is ready, otherwise a new mint. Refills after.
    public func take() async throws -> FlowAPI.VoiceToken {
        let current = spare
        spare = nil
        defer { refill() }
        if let current, Date.now.timeIntervalSince(current.mintedAt) < maxAge,
           let token = try? await current.task.value {
            return token
        }
        return try await mint()
    }

    /// Mints a spare if none is ready (the app came to the foreground).
    public func warm() {
        if let spare, Date.now.timeIntervalSince(spare.mintedAt) < maxAge { return }
        refill()
    }

    public func clear() {
        spare?.task.cancel()
        spare = nil
    }

    private func refill() {
        let mint = self.mint
        spare = (Date.now, Task { try await mint() })
    }
}
