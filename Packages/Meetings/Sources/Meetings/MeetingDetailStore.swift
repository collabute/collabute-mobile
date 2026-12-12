import Foundation
import Networking
import Observation
import Realtime

/// Everything the meeting detail shows, loaded the way desktop's meeting
/// detail does: detail + transcript, smart actions, trail and prep report.
@MainActor
@Observable
public final class MeetingDetailStore {
    public enum TranscriptState: Equatable { case loading, loaded, missing, failed(String) }

    public let meetingId: String
    let api: MeetingsAPI
    private let currentUserFirstName: String?

    public private(set) var detail: MeetingDetail? {
        didSet { if oldValue?.participants != detail?.participants || oldValue?.participantsPreview != detail?.participantsPreview { rebuildTranscript() } }
    }
    public private(set) var transcript: MeetingTranscriptResponse? {
        didSet { rebuildTranscript() }
    }
    public private(set) var transcriptState: TranscriptState = .loading
    /// Speaker turns, built once per transcript instead of on every redraw.
    private(set) var transcriptLayout = TranscriptLayout(blocks: [])
    public private(set) var actions: [DetectedAction] = []
    public private(set) var trail: MeetingTrailResponse?
    public private(set) var prep: MeetingPrepReport?
    public private(set) var loadError: String?
    /// The meeting no longer exists (deleted here or on another device, or
    /// removed after its recording failed to start).
    public private(set) var isGone = false
    public private(set) var isRegenerating = false
    /// Actions being dispatched or dismissed right now.
    public private(set) var busyActionIds: Set<String> = []
    /// A short result line to show after an action ("Sent to #launch").
    public var notice: String?

    private var pollTask: Task<Void, Never>?
    private var livePollTask: Task<Void, Never>?

    public init(meetingId: String, api: MeetingsAPI, currentUserFirstName: String? = nil) {
        self.meetingId = meetingId
        self.api = api
        self.currentUserFirstName = currentUserFirstName
    }

    public var shownActions: [DetectedAction] { actions.filter(\.isShown) }
    public var pendingActions: [DetectedAction] { shownActions.filter(\.isPending) }

    /// Notes the user keeps for this meeting. Desktop keeps notes local-first and
    /// the server has no notes endpoint yet, so they stay on the phone, kept
    /// per signed-in account.
    public var notes: String {
        get { MeetingLocalData.notes(meetingId: meetingId, owner: MeetingLocalData.currentOwner) }
        set { MeetingLocalData.setNotes(newValue, meetingId: meetingId, owner: MeetingLocalData.currentOwner) }
    }

    // MARK: - Loading

    public func load() async {
        async let detailTask: Void = loadDetail()
        async let transcriptTask: Void = loadTranscript()
        async let actionsTask: Void = loadActions()
        async let trailTask: Void = loadTrail()
        async let prepTask: Void = loadPrep()
        _ = await (detailTask, transcriptTask, actionsTask, trailTask, prepTask)
        startBriefPollIfNeeded()
        startLivePollIfNeeded()
    }

    public func loadDetail() async {
        do {
            detail = try await api.detail(id: meetingId)
            loadError = nil
        } catch let error as APIError where error.isNotFound {
            isGone = true
            stop()
        } catch is CancellationError {
        } catch {
            if detail == nil { loadError = UserFacingError.message(for: error) }
        }
    }

    public func loadTranscript() async {
        if transcript == nil { transcriptState = .loading }
        do {
            transcript = try await api.transcript(id: meetingId)
            transcriptState = .loaded
        } catch let error as APIError where error.isNotFound {
            if transcript == nil { transcriptState = .missing }
        } catch is CancellationError {
        } catch {
            if transcript == nil { transcriptState = .failed(UserFacingError.message(for: error)) }
        }
    }

    public func loadActions() async {
        if let response = try? await api.actions(meetingId: meetingId) {
            actions = response.actions
        }
    }

    public func loadTrail() async {
        if let trail = try? await api.trail(meetingId: meetingId) {
            self.trail = trail
        }
    }

    public func loadPrep() async {
        if let report = try? await api.prepReport(meetingId: meetingId) {
            prep = report
        }
    }

    private func rebuildTranscript() {
        let speakers = TranscriptSpeakers(
            participants: detail?.participants ?? [],
            participantsPreview: detail?.participantsPreview ?? [],
            currentUserFirstName: currentUserFirstName
        )
        transcriptLayout = TranscriptLayout(blocks: speakers.blocks(transcript?.segments ?? []))
    }

    /// Polls while the brief is missing and the meeting is still being written
    /// up, in case the socket events don't arrive (desktop polls every second).
    private func startBriefPollIfNeeded() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var attempt = 0
            while true {
                guard !Task.isCancelled else { return }
                let delay: Duration? = {
                    guard let self, self.needsBrief, !self.isGone else { return nil }
                    return Self.briefPollDelay(attempt: attempt, isProcessing: self.isBeingWrittenUp)
                }()
                guard let delay else { return }
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled, self.needsBrief, !self.isGone else { return }
                await self.loadDetail()
                if self.transcript == nil || self.transcript?.segments.isEmpty == true {
                    await self.loadTranscript()
                }
                attempt += 1
            }
        }
    }

    /// Every second for the first 20 s, every 5 s for the next two minutes,
    /// then every 15 s for as long as the meeting is still being written up.
    /// A meeting that is done but has no brief (summaries off) stops there.
    nonisolated static func briefPollDelay(attempt: Int, isProcessing: Bool) -> Duration? {
        switch attempt {
        case ..<20: return .seconds(1)
        case ..<44: return .seconds(5)
        default: return isProcessing ? .seconds(15) : nil
        }
    }

    private var isBeingWrittenUp: Bool {
        guard let detail else { return true }
        return detail.status == .processing || detail.status == .transcriptReady
    }

    /// A meeting recorded elsewhere (the Mac) can stay live for a while: the
    /// desktop retries ending it for up to about 30 minutes, or deletes it if
    /// the recording never started. Without the socket nothing would tell
    /// this screen, so check every 20 seconds while it says live.
    private func startLivePollIfNeeded() {
        livePollTask?.cancel()
        guard detail?.status == .inProgress else { return }
        livePollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled else { return }
                await self.loadDetail()
                guard !self.isGone, self.detail?.status == .inProgress else {
                    if !self.isGone { Task { await self.load() } }
                    return
                }
            }
        }
    }

    private var needsBrief: Bool {
        guard let detail else { return true }
        let hasBrief = !(detail.brief ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch detail.status {
        case .processing, .transcriptReady: return !hasBrief
        case .completed: return !hasBrief && detail.hasTranscription
        default: return false
        }
    }

    public func stop() {
        pollTask?.cancel()
        livePollTask?.cancel()
    }

    // MARK: - Actions

    public func regenerateSummary() async {
        isRegenerating = true
        defer { isRegenerating = false }
        do {
            try await api.regenerateSummary(id: meetingId)
            await loadDetail()
        } catch {
            notice = UserFacingError.message(for: error)
        }
    }

    /// Approve: hands the action to its pipeline. Returns a chat prompt when the
    /// server wants the chat to finish it.
    @discardableResult
    public func approve(_ action: DetectedAction) async -> String? {
        busyActionIds.insert(action.id)
        defer { busyActionIds.remove(action.id) }
        do {
            let result = try await api.dispatchAction(meetingId: meetingId, actionId: action.id)
            setStatus(result.status, for: action.id)
            if let error = result.error, !result.success {
                notice = error
            } else if let target = result.messageTarget {
                notice = "Sent to \(target)"
            } else if result.success {
                notice = "Done: \(action.proposal.title)"
            }
            await loadTrail()
            return result.chatPrompt
        } catch {
            notice = UserFacingError.message(for: error)
            return nil
        }
    }

    public func dismiss(_ action: DetectedAction) async {
        busyActionIds.insert(action.id)
        defer { busyActionIds.remove(action.id) }
        do {
            try await api.dismissAction(meetingId: meetingId, actionId: action.id)
            setStatus("DISMISSED", for: action.id)
        } catch {
            notice = UserFacingError.message(for: error)
        }
    }

    /// "What can I do with this?" for a transcript passage.
    public func detect(text: String, segmentId: String?, startTime: Double?) async -> DetectedAction? {
        do {
            let action = try await api.detectAction(meetingId: meetingId, text: text, segmentId: segmentId, startTime: startTime)
            if !actions.contains(where: { $0.id == action.id }) { actions.append(action) }
            return action
        } catch {
            notice = UserFacingError.message(for: error)
            return nil
        }
    }

    private func setStatus(_ status: String, for id: String) {
        guard let index = actions.firstIndex(where: { $0.id == id }) else { return }
        actions[index].status = status
    }

    // MARK: - Prep

    public func generatePrep() async {
        guard let eventId = prep?.calendarEventId else { return }
        do {
            prep = try await api.generatePrepReport(calendarEventId: eventId, regenerate: true) ?? prep
        } catch {
            notice = UserFacingError.message(for: error)
        }
    }

    public func answerPrep(_ answer: String) async {
        guard let eventId = prep?.calendarEventId else { return }
        do {
            prep = try await api.answerPrepReport(calendarEventId: eventId, answer: answer) ?? prep
        } catch {
            notice = UserFacingError.message(for: error)
        }
    }

    // MARK: - Delete

    public func delete() async -> Bool {
        do {
            try await api.delete(id: meetingId)
            return true
        } catch let error as APIError where error.isNotFound {
            return true
        } catch {
            notice = UserFacingError.message(for: error)
            return false
        }
    }
}
