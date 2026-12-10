import Audio
import AVFoundation
import Foundation
import MeetingsCore
import Networking
import Observation
import os
import WatchKit
import WatchSync

private let watchRecLog = Logger(subsystem: "com.collabute.mobile.watchkitapp", category: "recording")

/// Full-parity meeting recorder for Apple Watch:
/// - Creates ad-hoc (`quickStart`) or calendar-linked (`startMeeting(for:)`) meetings
///   using the exact same `MeetingsAPI` as iOS & Desktop.
/// - Captures audio with `AudioCaptureService` (background audio mode keeps
///   capture active when the wrist lowers or screen sleeps).
/// - Streams 500 ms acknowledged chunks over `AudioStreamClient` (Socket.IO `/ws`,
///   3-minute offline ring buffer, live `transcript:realtime` & speaker names).
/// - On Stop, flushes the backlog, sends `audio:end`, ends the meeting over REST
///   with the user's synced `WatchRecordingOptions` (triggering AI summary, action
///   items, tasks & push notifications identically to iOS), and persists pending
///   ends via `MeetingEndRetry` if offline.
@MainActor
@Observable
final class WatchMeetingRecorder {
    enum State: Equatable, Sendable {
        case idle
        case preparing
        case recording
        case paused
        case stopping
        case finished(meetingId: String, title: String)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .preparing, .recording, .paused, .stopping: return true
            default: return false
            }
        }
    }

    enum Delivery: Equatable, Sendable {
        case connecting
        case live
        case reconnecting(heldSeconds: Double)
        case losingAudio(lostSeconds: Double)
        case notSaving
        case transcriptionOff
    }

    private(set) var state: State = .idle
    private(set) var meetingId: String?
    private(set) var meetingTitle = "New Meeting"
    private(set) var startedAt: Date?
    private(set) var activeSince: Date?
    private var accumulated: TimeInterval = 0
    private(set) var transcript = LiveTranscript(meetingId: "")
    private(set) var audioLevel: Double = 0
    var needsVoiceConsent = false

    var elapsed: TimeInterval {
        accumulated + (activeSince.map { Date.now.timeIntervalSince($0) } ?? 0)
    }

    var delivery: Delivery {
        guard activeOptions.autoTranscribe else { return .transcriptionOff }
        guard let client = streamClient else { return state == .preparing ? .connecting : .notSaving }
        if client.isGivenUp { return .notSaving }
        switch client.connectionState {
        case .connected: return .live
        case .connecting: return .connecting
        case .reconnecting, .disconnected:
            return client.lostSeconds > 0
                ? .losingAudio(lostSeconds: client.lostSeconds)
                : .reconnecting(heldSeconds: client.heldSeconds)
        case .failed: return .notSaving
        }
    }

    private let sessionManager: WatchSessionManager
    private var captureService: AudioCaptureService?
    private var streamClient: AudioStreamClient?
    private var activeOptions = WatchRecordingOptions()
    private var calendarEvent: CalendarEvent?
    private var lease: MicrophoneArbiter.Lease?
    private var startAttempt: UUID?

    private var chunkPumpTask: Task<Void, Never>?
    private var transcriptPumpTask: Task<Void, Never>?
    private var namesPumpTask: Task<Void, Never>?
    private var levelPumpTask: Task<Void, Never>?
    private var eventPumpTask: Task<Void, Never>?

    private static var pendingAccount = "default"
    private static var pendingEnds: PendingMeetingEnds { PendingMeetingEnds(account: pendingAccount) }
    private static var retrying: Set<String> = []
    private static var recordingIds: Set<String> = []

    init(sessionManager: WatchSessionManager) {
        self.sessionManager = sessionManager
    }

    /// Resumes any meeting `POST /end` that didn't complete before the Watch app closed.
    func resumePendingEnds() {
        guard let userId = sessionManager.context.userId else { return }
        Self.pendingAccount = userId
        let pending = Self.pendingEnds.load().filter { !Self.recordingIds.contains($0) }
        guard !pending.isEmpty else { return }
        let api = sessionManager.meetingsAPI!
        let options = sessionManager.recordingOptions
        let body = MeetingsAPI.EndMeetingBody(
            autoSummary: options.autoSummary,
            extractActions: options.extractActions,
            pushTasks: options.pushTasks
        )
        for id in pending {
            Self.retryEnd(meetingId: id, api: api, body: body, immediately: true)
        }
    }

    private static func retryEnd(
        meetingId: String,
        api: MeetingsAPI,
        body: MeetingsAPI.EndMeetingBody,
        immediately: Bool
    ) {
        guard retrying.insert(meetingId).inserted else { return }
        let store = pendingEnds
        store.mark(meetingId, pending: true)
        Task { @MainActor in
            let outcome = await MeetingEndRetry.run(immediately: immediately) {
                _ = try await MeetingEndRetry.withDeadline(MeetingEndRetry.retryDeadline) {
                    try await api.endMeeting(id: meetingId, body: body)
                }
            }
            retrying.remove(meetingId)
            switch outcome {
            case .ended, .dropped:
                store.mark(meetingId, pending: false)
            case .gaveUp:
                break
            }
        }
    }

    // MARK: - Start

    func start(event: WatchUpcomingEvent? = nil) async {
        guard !state.isActive else { return }
        guard sessionManager.isSignedIn else {
            WKInterfaceDevice.current().play(.failure)
            state = .failed("Sign in on Collabute for iPhone first.")
            return
        }
        guard VoiceConsent.shared.isGranted else {
            needsVoiceConsent = true
            return
        }
        guard RecordingSlot.shared.claim(self) else {
            WKInterfaceDevice.current().play(.failure)
            state = .failed("A recording is already running.")
            return
        }

        let attempt = UUID()
        startAttempt = attempt
        accumulated = 0
        activeSince = nil
        startedAt = nil
        audioLevel = 0
        state = .preparing
        calendarEvent = event.map {
            CalendarEvent(
                id: $0.id,
                title: $0.title,
                startTime: $0.startTime,
                endTime: $0.endTime,
                meetingUrl: $0.meetingUrl
            )
        }
        meetingTitle = event?.title.isEmpty == false ? event!.title : "New Meeting"

        let options = sessionManager.recordingOptions
        activeOptions = options
        // Watch microphone captures cleanly at 16 kHz (or 48 kHz if hiFi is enabled).
        let targetRate: Double = options.hiFi ? 48_000 : 16_000

        guard await microphoneAccess() else {
            guard startAttempt == attempt else { return }
            failStart("Allow Microphone access in Watch Settings.")
            return
        }
        guard startAttempt == attempt else { return }

        let capture = AudioCaptureService(sampleRate: targetRate)
        captureService = capture

        do {
            lease = try MicrophoneArbiter.shared.acquire(.meeting) {}
        } catch {
            failStart(error.localizedDescription)
            return
        }

        let meeting: MeetingListItem
        do {
            meeting = try await createMeeting()
        } catch {
            guard startAttempt == attempt else { return }
            failStart(UserFacingError.message(for: error))
            return
        }
        guard startAttempt == attempt else {
            await Self.discardMeeting(meeting.id, api: sessionManager.meetingsAPI)
            return
        }

        meetingId = meeting.id
        if let title = meeting.title, !title.isEmpty { meetingTitle = title }
        transcript = LiveTranscript(meetingId: meeting.id)

        if options.autoTranscribe {
            let client = AudioStreamClient(
                wsBaseURL: CBEnvironment.wsURL,
                tokenProvider: { [weak sessionManager] in await sessionManager?.validAccessToken() },
                meetingId: meeting.id,
                diarize: options.diarize,
                appVersion: Self.appVersion
            )
            streamClient = client

            let transcripts = client.transcripts()
            transcriptPumpTask = Task { [weak self] in
                for await segment in transcripts {
                    self?.transcript.upsert(segment)
                }
            }
            let names = client.speakerNames()
            namesPumpTask = Task { [weak self] in
                for await event in names {
                    self?.transcript.apply(event)
                }
            }

            await client.connect()
            guard startAttempt == attempt else {
                await abandonStart(meetingId: meeting.id)
                return
            }

            let chunks = await capture.chunks()
            chunkPumpTask = Task { [weak client] in
                for await chunk in chunks {
                    client?.sendChunk(chunk)
                }
            }
        }

        let levels = await capture.levels()
        levelPumpTask = Task { [weak self] in
            for await level in levels {
                self?.audioLevel = level
            }
        }
        let events = await capture.events()
        eventPumpTask = Task { [weak self] in
            for await event in events {
                self?.handleCaptureEvent(event)
            }
        }

        do {
            try await capture.start(meetingId: meeting.id)
        } catch {
            await abandonStart(meetingId: meeting.id)
            failStart("Couldn't start the Watch microphone.")
            return
        }
        guard startAttempt == attempt else {
            await abandonStart(meetingId: meeting.id)
            return
        }

        Self.pendingAccount = sessionManager.context.userId ?? "default"
        Self.pendingEnds.mark(meeting.id, pending: true)
        Self.recordingIds.insert(meeting.id)
        let now = Date.now
        startedAt = now
        activeSince = now
        state = .recording
        WKInterfaceDevice.current().play(.start)
        sessionManager.notifyMeetingEvent(WatchMeetingEvent(kind: .started, meetingId: meeting.id, title: meetingTitle))
    }

    func pause() {
        guard state == .recording else { return }
        if let since = activeSince {
            accumulated += Date.now.timeIntervalSince(since)
            activeSince = nil
        }
        Task { await captureService?.pause() }
        audioLevel = 0
        state = .paused
        WKInterfaceDevice.current().play(.click)
    }

    func resume() {
        guard state == .paused, let capture = captureService else { return }
        Task {
            do {
                try await capture.resume()
                activeSince = Date.now
                state = .recording
                WKInterfaceDevice.current().play(.start)
            } catch {
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    func stop(save: Bool = true) {
        switch state {
        case .preparing:
            startAttempt = nil
            releaseResources()
            state = .idle
            return
        case .recording, .paused:
            break
        default:
            return
        }

        if let since = activeSince {
            accumulated += Date.now.timeIntervalSince(since)
            activeSince = nil
        }
        audioLevel = 0
        let id = meetingId
        let title = meetingTitle
        state = .stopping
        WKInterfaceDevice.current().play(.stop)

        Task {
            await finishStop(save: save, meetingId: id, title: title)
        }
    }

    func dismissFinished() {
        if case .finished = state {
            state = .idle
            meetingId = nil
        } else if case .failed = state {
            state = .idle
            meetingId = nil
        }
    }

    // MARK: - Internals

    private func createMeeting() async throws -> MeetingListItem {
        if let event = calendarEvent, let id = try? await sessionManager.meetingsAPI.startMeeting(for: event) {
            return MeetingListItem(
                id: id, title: event.title, source: .manual, status: .inProgress,
                scheduledStart: event.startTime, actualStart: Date(), actualEnd: nil, createdAt: Date(),
                participantCount: event.attendees.count, taskCount: 0, hasTranscription: false,
                mode: .standard, participantsPreview: nil, viewerAccess: nil
            )
        }
        return try await sessionManager.meetingsAPI.quickStart(title: calendarEvent?.title)
    }

    private func finishStop(save: Bool, meetingId: String?, title: String) async {
        if let meetingId { Self.recordingIds.remove(meetingId) }
        if let capture = captureService {
            await capture.stop()
            captureService = nil
        }
        await chunkPumpTask?.value
        cancelPumps()

        if let client = streamClient {
            _ = await client.finishAndDisconnect(handOver: save)
            streamClient = nil
        }

        releaseResources()

        guard let id = meetingId else {
            state = .idle
            return
        }

        guard save else {
            await Self.discardMeeting(id, api: sessionManager.meetingsAPI)
            state = .idle
            return
        }

        Self.pendingAccount = sessionManager.context.userId ?? "default"
        Self.pendingEnds.mark(id, pending: true)
        let body = MeetingsAPI.EndMeetingBody(
            autoSummary: activeOptions.autoSummary,
            extractActions: activeOptions.extractActions,
            pushTasks: activeOptions.pushTasks
        )
        let api = sessionManager.meetingsAPI!
        do {
            _ = try await MeetingEndRetry.withDeadline(MeetingEndRetry.firstCallDeadline) {
                try await api.endMeeting(id: id, body: body)
            }
            Self.pendingEnds.mark(id, pending: false)
        } catch {
            watchRecLog.warning("watch endMeeting failed: \(error.localizedDescription, privacy: .public)")
            if MeetingEndRetry.shouldRetry(after: error) {
                Self.retryEnd(meetingId: id, api: api, body: body, immediately: false)
            } else {
                Self.pendingEnds.mark(id, pending: false)
            }
        }

        WKInterfaceDevice.current().play(.success)
        state = .finished(meetingId: id, title: title)
        sessionManager.notifyMeetingEvent(WatchMeetingEvent(kind: .finished, meetingId: id, title: title))
        Task { await sessionManager.refreshMeetings() }
    }

    private func abandonStart(meetingId: String) async {
        Self.recordingIds.remove(meetingId)
        if let capture = captureService {
            await capture.stop()
            captureService = nil
        }
        cancelPumps()
        if let client = streamClient {
            _ = await client.finishAndDisconnect(handOver: false)
            streamClient = nil
        }
        releaseResources()
        await Self.discardMeeting(meetingId, api: sessionManager.meetingsAPI)
    }

    private func failStart(_ message: String) {
        startAttempt = nil
        if let capture = captureService {
            Task { await capture.stop() }
            captureService = nil
        }
        cancelPumps()
        if let client = streamClient {
            Task { _ = await client.finishAndDisconnect(handOver: false) }
            streamClient = nil
        }
        releaseResources()
        WKInterfaceDevice.current().play(.failure)
        state = .failed(message)
    }

    private func handleCaptureEvent(_ event: AudioCaptureService.Event) {
        switch event {
        case .interrupted:
            if state == .recording {
                if let since = activeSince {
                    accumulated += Date.now.timeIntervalSince(since)
                    activeSince = nil
                }
                audioLevel = 0
                state = .paused
            }
        case .resumed:
            if state == .paused {
                activeSince = Date.now
                state = .recording
            }
        case .needsResume:
            if state == .paused {
                resume()
            }
        case .failed(let message):
            watchRecLog.warning("watch capture failed: \(message, privacy: .public)")
            if state == .recording {
                if let since = activeSince {
                    accumulated += Date.now.timeIntervalSince(since)
                    activeSince = nil
                }
                audioLevel = 0
                state = .paused
            }
        }
    }

    private func cancelPumps() {
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        namesPumpTask?.cancel(); namesPumpTask = nil
        levelPumpTask?.cancel(); levelPumpTask = nil
        eventPumpTask?.cancel(); eventPumpTask = nil
    }

    private func releaseResources() {
        MicrophoneArbiter.shared.release(lease)
        lease = nil
        RecordingSlot.shared.release(self)
    }

    private func microphoneAccess() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    private static func discardMeeting(_ id: String, api: MeetingsAPI) async {
        pendingEnds.mark(id, pending: false)
        do {
            try await api.delete(id: id)
        } catch APIError.notFound {
        } catch {
            _ = try? await api.endMeeting(id: id)
        }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "watchos-\(version)+\(build)"
    }
}
