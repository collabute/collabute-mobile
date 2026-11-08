import Foundation
import Networking
import Observation
import Realtime

/// Everything the meeting detail shows, loaded the way desktop's meeting
/// detail does: detail + transcript, smart actions, trail and prep report.
@MainActor
@Observable
public final class MeetingDetailStore {
    public let meetingId: String
    let api: MeetingsAPI

    public private(set) var detail: MeetingDetail?
    public private(set) var transcript: MeetingTranscriptResponse?
    public private(set) var actions: [DetectedAction] = []
    public private(set) var trail: MeetingTrailResponse?
    public private(set) var prep: MeetingPrepReport?
    public private(set) var loadError: String?
    public private(set) var isRegenerating = false
    /// Actions being dispatched or dismissed right now.
    public private(set) var busyActionIds: Set<String> = []
    /// A short result line to show after an action ("Sent to #launch").
    public var notice: String?

    private var pollTask: Task<Void, Never>?

    public init(meetingId: String, api: MeetingsAPI) {
        self.meetingId = meetingId
        self.api = api
    }

    public var shownActions: [DetectedAction] { actions.filter(\.isShown) }
    public var pendingActions: [DetectedAction] { shownActions.filter(\.isPending) }

    /// Notes the user keeps for this meeting. Desktop keeps notes local-first and
    /// the server has no notes endpoint yet, so they stay on the phone.
    public var notes: String {
        get { UserDefaults.standard.string(forKey: "meeting.notes.\(meetingId)") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "meeting.notes.\(meetingId)") }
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
    }

    public func loadDetail() async {
        do {
            detail = try await api.detail(id: meetingId)
            loadError = nil
        } catch {
            if detail == nil { loadError = UserFacingError.message(for: error) }
        }
    }

    public func loadTranscript() async {
        if let transcript = try? await api.transcript(id: meetingId) {
            self.transcript = transcript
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

    /// Desktop polls every second while the brief is missing and the meeting is
    /// still being written up, in case the socket events don't arrive.
    private func startBriefPollIfNeeded() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            for _ in 0..<180 {
                guard let self, !Task.isCancelled else { return }
                guard self.needsBrief else { return }
                try? await Task.sleep(for: .seconds(1))
                await self.loadDetail()
                if self.transcript == nil || self.transcript?.segments.isEmpty == true {
                    await self.loadTranscript()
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
