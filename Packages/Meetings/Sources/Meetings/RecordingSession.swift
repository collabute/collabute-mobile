import Foundation
import SwiftUI
import Observation
import OSLog
import Audio
import Networking

private let recLog = Logger(subsystem: "com.collabute.mobile", category: "Recording")

/// Per-recording configuration derived from the user's SettingsPrefs. The app
/// snapshots these at recording start; RecordingSession doesn't observe prefs
/// across a running session — changing toggles mid-recording is intentionally
/// a no-op so mid-meeting reroutes can't silently corrupt a transcript.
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

/// Orchestrates the full capture lifecycle for one meeting.
///
/// Flow:
/// 1. `start()` → request mic permission, call `quickStart` to create a
///    meeting, connect to the Socket.IO `/ws` namespace, start audio capture.
/// 2. Capture chunks (16 kHz Float32 mono, 500 ms) stream through the
///    `AudioStreamClient` to the backend.
/// 3. Incoming `transcript:realtime` segments are exposed via
///    `latestTranscripts` (last two, for the live strip).
/// 4. `stop(save:)` → stops capture, flushes pending chunks, emits `audio:end`
///    + `meeting:leave`, disconnects, calls `end-meeting` REST endpoint.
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

    public private(set) var state: State = .idle
    public private(set) var startedAt: Date?
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var meetingId: String?
    public private(set) var latestTranscripts: [LiveTranscriptSegment] = []
    public private(set) var permissionDenied: Bool = false
    public private(set) var audioLevel: Double = 0

    private let api: MeetingsAPI
    private let tokenProvider: @Sendable () async -> String?
    private let wsBaseURL: URL
    private let optionsProvider: @MainActor () -> RecordingOptions

    private var captureService: AudioCaptureService
    private var streamClient: AudioStreamClient?
    private var activeOptions: RecordingOptions = .init()

    private var tickTask: Task<Void, Never>?
    private var chunkPumpTask: Task<Void, Never>?
    private var transcriptPumpTask: Task<Void, Never>?
    /// Set before start() to record a calendar meeting: the meeting is linked
    /// to the event (externalId) instead of being an ad-hoc quick start.
    public var calendarEvent: CalendarEvent?
    private var levelPumpTask: Task<Void, Never>?
    private var chunksSent: Int = 0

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
        // Initial capture service; rebuilt in start() at the chosen sample rate.
        self.captureService = AudioCaptureService(sampleRate: 16_000)
    }

    // MARK: - Public API

    public func start() async {
        guard state == .idle || state.isFailure else { return }
        permissionDenied = false
        state = .preparing
        latestTranscripts = []

        // Snapshot the user's recording prefs. These are applied at start
        // and do not change across a running session.
        let options = optionsProvider()
        self.activeOptions = options
        recLog.info("start options autoTranscribe=\(options.autoTranscribe) diarize=\(options.diarize) hiFi=\(options.hiFi)")

        // Rebuild the capture service at the right sample rate.
        let targetSampleRate: Double = options.hiFi ? 48_000 : 16_000
        if self.captureService.sampleRate != targetSampleRate {
            self.captureService = AudioCaptureService(sampleRate: targetSampleRate)
        }

        // 1. Permission
        let permission = AudioCaptureService.currentPermission()
        if permission == .denied {
            permissionDenied = true
            state = .failed(message: "Microphone access is required.")
            return
        }
        if permission == .undetermined {
            let granted = await AudioCaptureService.requestMicrophonePermission()
            if !granted {
                permissionDenied = true
                state = .failed(message: "Microphone access is required.")
                return
            }
        }

        // 2. Create meeting on backend
        let meeting: MeetingListItem
        do {
            if let event = calendarEvent,
               let id = try? await api.startMeeting(for: event) {
                meeting = MeetingListItem(
                    id: id, title: event.title, source: .manual, status: .inProgress,
                    scheduledStart: event.startTime, actualStart: Date(), actualEnd: nil, createdAt: Date(),
                    participantCount: event.attendees.count, taskCount: 0, hasTranscription: false,
                    mode: .standard, participantsPreview: nil, viewerAccess: nil
                )
            } else {
                meeting = try await api.quickStart(title: calendarEvent?.title)
            }
        } catch {
            #if DEBUG
            // Dev fallback — still let the user see the recording UI without a live backend.
            meeting = MeetingListItem(
                id: "dev-\(UUID().uuidString.prefix(8))",
                title: "New meeting",
                source: .manual, status: .inProgress,
                scheduledStart: nil, actualStart: Date(), actualEnd: nil, createdAt: Date(),
                participantCount: 0, taskCount: 0, hasTranscription: false,
                mode: .standard, participantsPreview: nil, viewerAccess: nil
            )
            #else
            state = .failed(message: UserFacingError.message(for: error))
            return
            #endif
        }
        meetingId = meeting.id

        // 3. Connect WS (skipped if no token available OR autoTranscribe is off).
        // When auto-transcribe is disabled we capture locally (so the waveform
        // still animates from mic input) but don't stream to the backend, and
        // no transcripts will arrive.
        if options.autoTranscribe, let token = await tokenProvider() {
            recLog.info("creating AudioStreamClient meeting=\(meeting.id, privacy: .public) diarize=\(options.diarize)")
            let client = AudioStreamClient(
                wsBaseURL: wsBaseURL,
                token: token,
                meetingId: meeting.id,
                diarize: options.diarize
            )
            streamClient = client
            await client.connect()

            // Pump capture chunks → stream client
            let chunkStream = await captureService.chunks()
            chunkPumpTask = Task { [weak self] in
                for await chunk in chunkStream {
                    guard !Task.isCancelled else { break }
                    await MainActor.run {
                        self?.streamClient?.sendChunk(chunk)
                        self?.chunksSent += 1
                        if let n = self?.chunksSent, n % 10 == 0 {
                            recLog.debug("chunks sent=\(n)")
                        }
                    }
                }
                recLog.info("chunk pump ended")
            }
            // Pump transcripts from stream client
            let transcriptStream = client.transcripts()
            transcriptPumpTask = Task { [weak self] in
                for await segment in transcriptStream {
                    guard !Task.isCancelled else { break }
                    await MainActor.run { self?.handleTranscript(segment) }
                }
                recLog.info("transcript pump ended")
            }
        } else if !options.autoTranscribe {
            recLog.info("autoTranscribe off — capturing locally, no WS / no transcripts")
        } else {
            recLog.warning("no access token — skipping WS connect (dev bypass)")
        }

        // Pump mic RMS levels → audioLevel so the waveform reflects the user.
        // Runs even without a WS token so preview works offline.
        let levelStream = await captureService.levels()
        levelPumpTask = Task { [weak self] in
            for await level in levelStream {
                guard !Task.isCancelled else { break }
                await MainActor.run { self?.audioLevel = level }
            }
        }

        // 4. Start capture
        do {
            try await captureService.start(meetingId: meeting.id)
        } catch AudioCaptureService.CaptureError.permissionDenied {
            permissionDenied = true
            state = .failed(message: "Microphone access is required.")
            return
        } catch {
            state = .failed(message: UserFacingError.message(for: error))
            return
        }

        startedAt = Date()
        startTicking()
        state = .recording
        recLog.info("state → recording meeting=\(meeting.id, privacy: .public)")
    }

    public func togglePause() async {
        switch state {
        case .recording:
            await captureService.pause()
            state = .paused
            stopTicking()
        case .paused:
            do { try await captureService.resume(); state = .recording; startTicking() }
            catch { state = .failed(message: UserFacingError.message(for: error)) }
        default:
            break
        }
    }

    public func stop(save: Bool) {
        guard state != .stopping, state != .idle, !state.isFailure else {
            recLog.info("stop ignored — already in state=\(String(describing: self.state), privacy: .public)")
            return
        }
        recLog.info("stop requested save=\(save)")

        // Snapshot the things the background cleanup task will consume.
        let id = meetingId
        let options = activeOptions
        let client = streamClient
        let capture = captureService
        let shouldSave = save

        // Cancel pumps synchronously — these have no blocking teardown.
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        levelPumpTask?.cancel(); levelPumpTask = nil
        stopTicking()
        audioLevel = 0
        streamClient = nil

        state = .stopping
        recLog.info("stop — cleanup/finalization running")

        Task { [weak self] in
            await self?.finishStop(
                capture: capture,
                client: client,
                shouldSave: shouldSave,
                meetingId: id,
                options: options
            )
        }
    }

    public func cancelAndDiscard() {
        stop(save: false)
    }

    public func retryFinalize() async {
        guard let id = meetingId else { return }
        state = .stopping
        await finalizeMeeting(id: id, options: activeOptions)
    }

    private func finishStop(
        capture: AudioCaptureService,
        client: AudioStreamClient?,
        shouldSave: Bool,
        meetingId id: String?,
        options: RecordingOptions
    ) async {
        await capture.stop()
        if let client {
            await client.finishAndDisconnect()
        }
        guard shouldSave, let id else {
            state = .idle
            meetingId = nil
            startedAt = nil
            elapsed = 0
            recLog.info("discard cleanup complete")
            return
        }
        await finalizeMeeting(id: id, options: options)
    }

    private func finalizeMeeting(id: String, options: RecordingOptions) async {
        let body = MeetingsAPI.EndMeetingBody(
            autoSummary: options.autoSummary,
            extractActions: options.extractActions,
            pushTasks: options.pushTasks
        )
        do {
            _ = try await api.endMeeting(id: id, body: body)
            state = .finished(meetingId: id)
            recLog.info("endMeeting ok id=\(id, privacy: .public)")
        } catch {
            let message = UserFacingError.message(for: error)
            state = .failed(message: "Couldn't finish saving this meeting. \(message)")
            recLog.warning("endMeeting failed: \(message, privacy: .private)")
        }
    }

    // MARK: - Transcript rolling

    private func handleTranscript(_ segment: LiveTranscriptSegment) {
        recLog.info("transcript arrived isFinal=\(segment.isFinal) len=\(segment.text.count)")
        // Keep only the last two lines (mockup shows 2 max).
        // xAI emits two events per utterance — chunk-final (is_final=true,
        // speech_final=false) then utterance-final (is_final=true,
        // speech_final=true) with different IDs but same text. Dedup by
        // (text, speaker) so they collapse into a single visible row.
        if let last = latestTranscripts.last,
           last.id == segment.id ||
           (last.text == segment.text && last.speaker == segment.speaker) {
            latestTranscripts[latestTranscripts.count - 1] = segment
        } else {
            latestTranscripts.append(segment)
            if latestTranscripts.count > 2 { latestTranscripts.removeFirst(latestTranscripts.count - 2) }
        }
    }

    // MARK: - Timer

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                await MainActor.run {
                    guard let self, let started = self.startedAt else { return }
                    self.elapsed = Date().timeIntervalSince(started)
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel(); tickTask = nil
    }
}

private extension RecordingSession.State {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
