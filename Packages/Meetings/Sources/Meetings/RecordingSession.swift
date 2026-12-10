import Foundation
import SwiftUI
import Observation
import OSLog
import UIKit
import UserNotifications
@preconcurrency import AVFoundation
import Audio
import Networking

private let recLog = Logger(subsystem: "com.collabute.mobile", category: "Recording")

/// Per-recording configuration derived from the user's SettingsPrefs. The app
/// snapshots these at recording start; RecordingSession doesn't observe prefs
/// across a running session, so mid-meeting toggles can't corrupt a transcript.
public struct RecordingOptions: Sendable, Hashable {
    public var autoTranscribe: Bool
    public var diarize: Bool
    public var hiFi: Bool
    public var autoSummary: Bool
    public var extractActions: Bool
    public var pushTasks: Bool

    public init(
        autoTranscribe: Bool = true,
        diarize: Bool = true,
        hiFi: Bool = false,
        autoSummary: Bool = true,
        extractActions: Bool = true,
        pushTasks: Bool = true
    ) {
        self.autoTranscribe = autoTranscribe
        self.diarize = diarize
        self.hiFi = hiFi
        self.autoSummary = autoSummary
        self.extractActions = extractActions
        self.pushTasks = pushTasks
    }
}

/// Orchestrates the capture lifecycle of one meeting.
///
/// 1. `start()` checks the microphone, takes it from Flow/Obvee, creates the
///    meeting (`quickStart` or the calendar event), opens the audio stream
///    and starts capture. Only one start runs at a time, app-wide.
/// 2. 500 ms chunks go to `AudioStreamClient`, which keeps them until the
///    server acknowledges them and holds about three minutes while offline.
/// 3. `transcript:realtime` (interim and final) and `transcript:speaker-names`
///    build `transcript`.
/// 4. `stop(save:)` stops capture (the last partial chunk included), hands
///    the backlog over, sends `audio:end`, then ends the meeting over REST.
///    A failed end is retried with backoff and survives the app being
///    killed (`resumePendingMeetingEnds`).
@Observable
@MainActor
public final class RecordingSession: Identifiable {
    public let id = UUID()

    public enum State: Equatable, Sendable {
        case idle
        case preparing
        case recording
        case paused
        case stopping
        case finished(meetingId: String)
        case failed(message: String)
    }

    /// Whether audio is reaching the server (desktop's recording pill).
    public enum Delivery: Equatable, Sendable {
        case connecting
        case live
        /// The link is down; audio is held and sent when it's back.
        case reconnecting
        /// The link has been down longer than the phone can hold audio: the
        /// oldest held audio is being dropped, `lostSeconds` so far.
        case losingAudio(lostSeconds: Double)
        /// The client gave up: audio isn't being saved.
        case notSaving
        /// Live transcription is off in Settings: nothing is sent.
        case transcriptionOff
    }

    public enum PauseReason: Equatable, Sendable {
        case user
        /// A call, Siri or another app took the microphone.
        case interruption
        case microphoneLost(String)
    }

    public private(set) var state: State = .idle
    public private(set) var startedAt: Date?
    /// Recording time so far, pauses excluded.
    public var elapsed: TimeInterval {
        accumulated + (activeSince.map { Date.now.timeIntervalSince($0) } ?? 0)
    }
    /// When the running stretch began (nil while paused); drives the timer.
    public private(set) var activeSince: Date?
    private var accumulated: TimeInterval = 0
    public private(set) var meetingId: String?
    public private(set) var transcript = LiveTranscript(meetingId: "")
    /// The last two lines, for compact displays.
    public var latestTranscripts: [LiveTranscriptSegment] { Array(transcript.lines.suffix(2)) }
    public private(set) var permissionDenied: Bool = false
    public private(set) var audioLevel: Double = 0
    public private(set) var pauseReason: PauseReason?

    public var delivery: Delivery {
        guard activeOptions.autoTranscribe else { return .transcriptionOff }
        guard let client = streamClient else { return state == .preparing ? .connecting : .notSaving }
        return Self.delivery(connection: client.connectionState, isGivenUp: client.isGivenUp, lostSeconds: client.lostSeconds)
    }

    nonisolated static func delivery(connection: AudioStreamClient.ConnectionState, isGivenUp: Bool, lostSeconds: Double) -> Delivery {
        if isGivenUp { return .notSaving }
        switch connection {
        case .connected: return .live
        case .connecting: return .connecting
        case .reconnecting, .disconnected: return lostSeconds > 0 ? .losingAudio(lostSeconds: lostSeconds) : .reconnecting
        case .failed: return .notSaving
        }
    }

    /// Seconds of audio that will never reach the server.
    public var lostSeconds: Double { streamClient?.lostSeconds ?? 0 }

    /// Seconds of audio held on the phone waiting for the server.
    public var heldSeconds: Double { streamClient?.heldSeconds ?? 0 }

    private let api: MeetingsAPI
    private let tokenProvider: @Sendable () async -> String?
    private let wsBaseURL: URL
    private let optionsProvider: @MainActor () -> RecordingOptions

    private var captureService: AudioCaptureService
    private var streamClient: AudioStreamClient?
    private var activeOptions: RecordingOptions = .init()
    private var lease: MicrophoneArbiter.Lease?
    /// Identifies the running start; a cancel clears it so a start that
    /// resumes after an await knows to clean up instead of recording.
    private var startAttempt: UUID?

    private var chunkPumpTask: Task<Void, Never>?
    private var transcriptPumpTask: Task<Void, Never>?
    private var namesPumpTask: Task<Void, Never>?
    private var levelPumpTask: Task<Void, Never>?
    private var eventPumpTask: Task<Void, Never>?
    /// Set before start() to record a calendar meeting: the meeting is linked
    /// to the event (externalId) instead of being an ad-hoc quick start.
    public var calendarEvent: CalendarEvent?

    public init(
        api: MeetingsAPI,
        tokenProvider: @escaping @Sendable () async -> String?,
        wsBaseURL: URL = CBEnvironment.wsURL,
        optionsProvider: @escaping @MainActor () -> RecordingOptions = { .init() }
    ) {
        self.api = api
        self.tokenProvider = tokenProvider
        self.wsBaseURL = wsBaseURL
        self.optionsProvider = optionsProvider
        self.captureService = AudioCaptureService(sampleRate: 16_000)
    }

    // MARK: - Start

    public func start() async {
        guard state == .idle || state.isFailure else { return }
        guard RecordingSlot.shared.claim(self) else {
            state = .failed(message: "Another recording is already running.")
            return
        }
        let attempt = UUID()
        startAttempt = attempt
        permissionDenied = false
        pauseReason = nil
        accumulated = 0
        activeSince = nil
        state = .preparing

        // 0. The voice disclosure, before anything else happens.
        let consent = await VoiceConsent.shared.request()
        guard startAttempt == attempt else { return }
        switch consent {
        case .granted:
            break
        case .declined:
            failStart("Recording needs your OK to send the meeting's audio to Collabute and its AI and transcription providers.")
            return
        case .needsForeground:
            failStart("Open Collabute to start recording.")
            return
        }

        let options = optionsProvider()
        activeOptions = options
        recLog.info("start autoTranscribe=\(options.autoTranscribe) diarize=\(options.diarize) hiFi=\(options.hiFi)")
        let targetSampleRate: Double = options.hiFi ? 48_000 : 16_000
        if captureService.sampleRate != targetSampleRate {
            captureService = AudioCaptureService(sampleRate: targetSampleRate)
        }

        // 1. Microphone access, before anything is created on the server.
        guard await Self.microphoneAccess() else {
            guard startAttempt == attempt else { return }
            permissionDenied = true
            failStart("Microphone access is required.")
            return
        }
        guard startAttempt == attempt else { return }

        // 2. Take the microphone from Flow or Obvee.
        do {
            lease = try MicrophoneArbiter.shared.acquire(.meeting) {}
        } catch {
            failStart(error.localizedDescription)
            return
        }

        // 3. Create the meeting.
        let meeting: MeetingListItem
        do {
            meeting = try await createMeeting()
        } catch {
            guard startAttempt == attempt else { return }
            #if DEBUG
            if ProcessInfo.processInfo.environment["CB_DEV_FAKE_SESSION"] == "1" {
                await beginCapture(meeting: Self.devMeeting(), options: options, attempt: attempt)
                return
            }
            #endif
            failStart(UserFacingError.message(for: error))
            return
        }
        guard startAttempt == attempt else {
            await Self.discardMeeting(meeting.id, api: api)
            return
        }
        await beginCapture(meeting: meeting, options: options, attempt: attempt)
    }

    private func createMeeting() async throws -> MeetingListItem {
        if let event = calendarEvent, let id = try? await api.startMeeting(for: event) {
            return MeetingListItem(
                id: id, title: event.title, source: .manual, status: .inProgress,
                scheduledStart: event.startTime, actualStart: Date(), actualEnd: nil, createdAt: Date(),
                participantCount: event.attendees.count, taskCount: 0, hasTranscription: false,
                mode: .standard, participantsPreview: nil, viewerAccess: nil
            )
        }
        return try await api.quickStart(title: calendarEvent?.title)
    }

    private func beginCapture(meeting: MeetingListItem, options: RecordingOptions, attempt: UUID) async {
        meetingId = meeting.id
        transcript = LiveTranscript(meetingId: meeting.id)

        if options.autoTranscribe {
            let client = AudioStreamClient(
                wsBaseURL: wsBaseURL,
                tokenProvider: tokenProvider,
                meetingId: meeting.id,
                diarize: options.diarize,
                appVersion: Self.appVersion
            )
            client.onGiveUp = { [weak self] _ in self?.notifyIfBackgrounded(.streamLost) }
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
            guard startAttempt == attempt else { return await abandonStart(meetingId: meeting.id) }

            let chunks = await captureService.chunks()
            chunkPumpTask = Task { [weak client] in
                for await chunk in chunks {
                    client?.sendChunk(chunk)
                }
            }
        } else {
            recLog.info("live transcription off: audio stays on the phone and isn't sent")
        }

        let levels = await captureService.levels()
        levelPumpTask = Task { [weak self] in
            for await level in levels {
                self?.audioLevel = level
            }
        }
        let events = await captureService.events()
        eventPumpTask = Task { [weak self] in
            for await event in events {
                self?.handleCapture(event)
            }
        }

        do {
            try await captureService.start(meetingId: meeting.id)
        } catch {
            guard startAttempt == attempt else { return await abandonStart(meetingId: meeting.id) }
            if case AudioCaptureService.CaptureError.permissionDenied = error { permissionDenied = true }
            await abandonStart(meetingId: meeting.id)
            failStart(permissionDenied ? "Microphone access is required." : "The microphone couldn't start. \(UserFacingError.message(for: error))")
            return
        }
        guard startAttempt == attempt else { return await abandonStart(meetingId: meeting.id) }

        #if DEBUG
        if ProcessInfo.processInfo.environment["CB_DEV_FAKE_TRANSCRIPT"] == "1" { playFakeTranscript(meetingId: meeting.id) }
        #endif
        // Owed an end from here on: if the app is killed mid-recording, the
        // next launch ends it.
        Self.pendingEnds.mark(meeting.id, pending: true)
        Self.recordingIds.insert(meeting.id)
        startedAt = Date()
        activeSince = startedAt
        state = .recording
        recLog.info("recording meeting=\(meeting.id, privacy: .public)")
    }

    #if DEBUG
    /// CB_DEV_FAKE_TRANSCRIPT=1: plays interim and final lines and a live
    /// speaker name through the real transcript model, for simulator checks.
    private func playFakeTranscript(meetingId: String) {
        let script: [(String, String, String, Bool)] = [
            ("l1", "me", "So the launch", false), ("l1", "me", "So the launch moves to Thursday.", true),
            ("l2", "them-1", "That works if", false), ("l2", "them-1", "That works if design signs off today.", true),
            ("l3", "them-1", "uh", false), ("l3", "them-1", "", true),
            ("l4", "me", "I'll ask Dana", false), ("l4", "me", "I'll ask Dana right after this.", true),
        ]
        transcriptPumpTask?.cancel()
        transcriptPumpTask = Task { [weak self] in
            var index = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                guard let self else { return }
                let (id, speaker, text, isFinal) = script[index % script.count]
                let round = index / script.count
                self.transcript.upsert(LiveTranscriptSegment(
                    id: "\(id)-\(round)", meetingId: meetingId, text: text, speaker: speaker,
                    startTime: 0, endTime: 0, confidence: 1, isFinal: isFinal, source: "microphone"
                ))
                if index == 3 { self.transcript.apply(LiveSpeakerNames(meetingId: meetingId, names: ["them-1": "Dana"])) }
                index += 1
            }
        }
    }
    #endif

    /// Undoes a start that won't record: no capture, no socket, and no empty
    /// meeting left in the list.
    private func abandonStart(meetingId id: String) async {
        cancelPumps()
        await captureService.stop()
        MicrophoneArbiter.shared.release(lease)
        lease = nil
        if let client = streamClient {
            streamClient = nil
            await client.finishAndDisconnect(handOver: false)
        }
        await Self.discardMeeting(id, api: api)
        if meetingId == id { meetingId = nil }
    }

    private func failStart(_ message: String) {
        MicrophoneArbiter.shared.release(lease)
        lease = nil
        startAttempt = nil
        state = .failed(message: message)
        RecordingSlot.shared.release(self)
    }

    // MARK: - Pause

    public func togglePause() async {
        switch state {
        case .recording:
            await captureService.pause()
            pauseClock()
            pauseReason = .user
            state = .paused
        case .paused:
            do {
                try await captureService.resume()
                resumeClock()
                pauseReason = nil
                state = .recording
            } catch {
                pauseReason = .microphoneLost("The microphone couldn't restart. \(UserFacingError.message(for: error))")
            }
        default:
            break
        }
    }

    private func handleCapture(_ event: AudioCaptureService.Event) {
        switch event {
        case .interrupted:
            guard state == .recording else { return }
            pauseClock()
            pauseReason = .interruption
            state = .paused
        case .resumed:
            guard state == .paused, pauseReason != .user else { return }
            resumeClock()
            pauseReason = nil
            state = .recording
        case .needsResume:
            if state == .recording { pauseClock(); state = .paused }
            if state == .paused, pauseReason == nil { pauseReason = .interruption }
        case .failed(let message):
            guard state == .recording || state == .paused else { return }
            pauseClock()
            pauseReason = .microphoneLost(message)
            state = .paused
            notifyIfBackgrounded(.captureLost)
        }
    }

    private func pauseClock() {
        if let since = activeSince { accumulated += Date.now.timeIntervalSince(since) }
        activeSince = nil
    }

    private func resumeClock() {
        if activeSince == nil { activeSince = Date.now }
    }

    // MARK: - Stop

    public func stop(save: Bool) {
        switch state {
        case .preparing:
            // Stop isn't offered while starting; cancelling discards, and the
            // start cleans up after its pending call.
            guard !save else { return }
            recLog.info("start cancelled")
            startAttempt = nil
            meetingId = nil
            MicrophoneArbiter.shared.release(lease)
            lease = nil
            state = .idle
            RecordingSlot.shared.release(self)
            return
        case .recording, .paused:
            break
        default:
            recLog.info("stop ignored in state \(String(describing: self.state), privacy: .public)")
            return
        }
        recLog.info("stop save=\(save)")
        let id = meetingId
        // A discarded meeting must not be opened by whoever presented us.
        if !save { meetingId = nil }
        pauseClock()
        levelPumpTask?.cancel(); levelPumpTask = nil
        audioLevel = 0
        state = .stopping

        let background = UIApplication.shared.beginBackgroundTask(withName: "recording.finish")
        // Strong: the finish must run even when nothing holds the session
        // any more (its screen went away mid-recording).
        Task {
            await finishStop(save: save, meetingId: id)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    public func cancelAndDiscard() {
        stop(save: false)
    }

    /// The recorder's screen went away while a recording was starting or
    /// running. A safety net: keep what was captured, and give the microphone
    /// and the recording slot back so Flow, Obvee and the next recording work.
    public func screenDismissed() {
        switch state {
        case .preparing: stop(save: false)
        case .recording, .paused: stop(save: true)
        default: break
        }
    }

    /// A recording is starting, running or stopping somewhere in the app;
    /// another one can't start until it's done.
    public static var isInProgress: Bool { RecordingSlot.shared.isOccupied }

    /// Tries the end call again now (the failure view's Try Again).
    public func retryFinalize() async {
        guard let id = meetingId, state.isFailure else { return }
        state = .stopping
        await finalizeMeeting(id: id)
    }

    private func finishStop(save: Bool, meetingId id: String?) async {
        if let id { Self.recordingIds.remove(id) }
        // The capture's stream ends after its last (partial) chunk; the pump
        // hands everything to the client before the backlog goes out.
        await captureService.stop()
        MicrophoneArbiter.shared.release(lease)
        lease = nil
        await chunkPumpTask?.value
        chunkPumpTask = nil
        eventPumpTask?.cancel(); eventPumpTask = nil

        if let client = streamClient {
            let handover = await client.finishAndDisconnect(handOver: save)
            if handover.undeliveredChunks > 0 {
                recLog.error("\(handover.undeliveredChunks) chunks (\(Int(handover.undeliveredSeconds))s) never reached the server")
            }
        }
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        namesPumpTask?.cancel(); namesPumpTask = nil

        guard save, let id else {
            if let id { await Self.discardMeeting(id, api: api) }
            streamClient = nil
            state = .idle
            startedAt = nil
            accumulated = 0
            RecordingSlot.shared.release(self)
            recLog.info("discarded")
            return
        }
        await finalizeMeeting(id: id)
    }

    private func finalizeMeeting(id: String) async {
        let api = self.api
        let body = MeetingsAPI.EndMeetingBody(
            autoSummary: activeOptions.autoSummary,
            extractActions: activeOptions.extractActions,
            pushTasks: activeOptions.pushTasks
        )
        do {
            _ = try await MeetingEndRetry.withDeadline(MeetingEndRetry.firstCallDeadline) {
                try await api.endMeeting(id: id, body: body)
            }
            Self.pendingEnds.mark(id, pending: false)
            state = .finished(meetingId: id)
            recLog.info("meeting ended id=\(id, privacy: .public)")
        } catch {
            let message = UserFacingError.message(for: error)
            recLog.warning("end call failed: \(String(describing: type(of: error)), privacy: .public)")
            if MeetingEndRetry.shouldRetry(after: error) {
                Self.retryEnd(meetingId: id, api: api, body: body)
                state = .failed(message: "Your recording is saved, but Collabute couldn't finish processing it yet. It will keep trying in the background. \(message)")
            } else {
                Self.pendingEnds.mark(id, pending: false)
                state = .failed(message: "Couldn't finish saving this meeting. \(message)")
            }
        }
        RecordingSlot.shared.release(self)
    }

    // MARK: - Pending ends (app-wide)

    private static var account = "default"
    private static var pendingEnds: PendingMeetingEnds { PendingMeetingEnds(account: account) }
    private static var retrying: Set<String> = []
    /// Meetings being recorded in this process, never resumed as orphans.
    private static var recordingIds: Set<String> = []

    /// Ends meetings an earlier run left in progress: a recording cut short
    /// because the app was killed, or a stop whose end call failed. Call at
    /// launch once signed in, and on every sign-in.
    public static func resumePendingMeetingEnds(accountId: String, api: MeetingsAPI) {
        account = accountId
        for meetingId in pendingEnds.load() where !recordingIds.contains(meetingId) {
            recLog.info("resuming end of meeting \(meetingId, privacy: .public)")
            retryEnd(meetingId: meetingId, api: api, immediately: true)
        }
    }

    private static func retryEnd(meetingId: String, api: MeetingsAPI, body: MeetingsAPI.EndMeetingBody = .init(), immediately: Bool = false) {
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
            case .ended:
                store.mark(meetingId, pending: false)
                recLog.info("ended meeting \(meetingId, privacy: .public) on retry")
            case .dropped:
                store.mark(meetingId, pending: false)
                recLog.warning("meeting \(meetingId, privacy: .public) end not retryable; dropped")
            case .gaveUp:
                recLog.error("gave up ending meeting \(meetingId, privacy: .public) for now; next launch retries")
            }
        }
    }

    /// Deletes a meeting nothing was recorded into (desktop: delete, else end).
    private static func discardMeeting(_ id: String, api: MeetingsAPI) async {
        pendingEnds.mark(id, pending: false)
        guard !id.hasPrefix("dev-") else { return }
        do {
            try await api.delete(id: id)
        } catch APIError.notFound {
        } catch {
            recLog.warning("couldn't delete discarded meeting; ending it instead")
            _ = try? await api.endMeeting(id: id)
        }
    }

    // MARK: - Helpers

    /// Whether the microphone may be used, asking when iOS hasn't yet.
    /// Every way into a recording goes through this before a meeting is made.
    public static func microphoneAccess() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "ios-\(version)+\(build)"
    }

    private enum Notice { case streamLost, captureLost }

    /// Tells a user who isn't looking that audio stopped being saved.
    private func notifyIfBackgrounded(_ notice: Notice) {
        guard UIApplication.shared.applicationState != .active else { return }
        let unsaved = notice == .streamLost ? heldSeconds + (streamClient?.lostSeconds ?? 0) : 0
        let saved = Int(max(0, elapsed - unsaved))
        let minutes = saved / 60, seconds = saved % 60
        let upTo = String(format: "%d:%02d", minutes, seconds)
        let content = UNMutableNotificationContent()
        switch notice {
        case .streamLost:
            content.title = "Recording isn't being saved"
            content.body = "Collabute lost its connection. About \(upTo) of the meeting reached Collabute; open Collabute to stop the recording."
        case .captureLost:
            content.title = "Recording paused"
            content.body = "The microphone stopped. The first \(upTo) of the meeting is saved; open Collabute to resume."
        }
        content.sound = .default
        content.userInfo = ["target": "recording"]
        let request = UNNotificationRequest(identifier: "recording.\(id.uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func cancelPumps() {
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        namesPumpTask?.cancel(); namesPumpTask = nil
        levelPumpTask?.cancel(); levelPumpTask = nil
        eventPumpTask?.cancel(); eventPumpTask = nil
    }

    #if DEBUG
    private static func devMeeting() -> MeetingListItem {
        MeetingListItem(
            id: "dev-\(UUID().uuidString.prefix(8))",
            title: "New meeting",
            source: .manual, status: .inProgress,
            scheduledStart: nil, actualStart: Date(), actualEnd: nil, createdAt: Date(),
            participantCount: 0, taskCount: 0, hasTranscription: false,
            mode: .standard, participantsPreview: nil, viewerAccess: nil
        )
    }
    #endif
}

extension RecordingSession.State {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    /// Recording or paused: a meeting is being captured. Controls that choose
    /// between "start" and "stop" treat both alike.
    public var isCapturing: Bool {
        self == .recording || self == .paused
    }
}
