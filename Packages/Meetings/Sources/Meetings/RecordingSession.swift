import Foundation
import SwiftUI
import Observation
import OSLog
import Audio
import Networking

private let recLog = Logger(subsystem: "com.collabute.mobile", category: "Recording")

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

    private let captureService = AudioCaptureService()
    private var streamClient: AudioStreamClient?

    private var tickTask: Task<Void, Never>?
    private var chunkPumpTask: Task<Void, Never>?
    private var transcriptPumpTask: Task<Void, Never>?
    private var levelPumpTask: Task<Void, Never>?
    private var chunksSent: Int = 0

    public init(
        api: MeetingsAPI,
        tokenProvider: @escaping @Sendable () async -> String?,
        wsBaseURL: URL = CBEnvironment.wsURL
    ) {
        self.api = api
        self.tokenProvider = tokenProvider
        self.wsBaseURL = wsBaseURL
    }

    // MARK: - Public API

    public func start() async {
        guard state == .idle || state.isFailure else { return }
        permissionDenied = false
        state = .preparing
        latestTranscripts = []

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
            meeting = try await api.quickStart(title: nil)
        } catch {
            let apiErr = (error as? APIError) ?? .transport(String(describing: error))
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
            state = .failed(message: apiErr.userMessage)
            return
            #endif
        }
        meetingId = meeting.id

        // 3. Connect WS (skipped if no token available — dev bypass path)
        if let token = await tokenProvider() {
            recLog.info("creating AudioStreamClient meeting=\(meeting.id, privacy: .public)")
            let client = AudioStreamClient(wsBaseURL: wsBaseURL, token: token, meetingId: meeting.id)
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
            state = .failed(message: String(describing: error))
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
            catch { state = .failed(message: String(describing: error)) }
        default:
            break
        }
    }

    public func stop(save: Bool) async {
        guard state != .stopping, state != .idle, !state.isFailure else {
            recLog.info("stop ignored — already in state=\(String(describing: self.state), privacy: .public)")
            return
        }
        recLog.info("stop requested save=\(save)")
        state = .stopping

        await captureService.stop()
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        levelPumpTask?.cancel(); levelPumpTask = nil
        stopTicking()
        audioLevel = 0

        if let client = streamClient {
            // Bound the WS finish so a hung socket can't keep the user on the
            // "Finishing up…" screen forever.
            let opTask = Task { await client.finishAndDisconnect() }
            await raceWithTimeout(opTask, seconds: 3, label: "finishAndDisconnect")
            streamClient = nil
        }

        if save, let id = meetingId {
            // Bound the REST call too. Backend has hung in TestFlight before;
            // user-facing UI must not depend on it returning.
            let opTask = Task {
                do {
                    _ = try await api.endMeeting(id: id)
                    recLog.info("endMeeting ok id=\(id, privacy: .public)")
                } catch {
                    recLog.warning("endMeeting failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            await raceWithTimeout(opTask, seconds: 5, label: "endMeeting")
            state = .finished(meetingId: id)
        } else {
            state = .idle
            meetingId = nil
            startedAt = nil
            elapsed = 0
        }
        recLog.info("stop complete — final state=\(String(describing: self.state), privacy: .public) chunksSent=\(self.chunksSent)")
    }

    /// Returns when `op` finishes OR `seconds` elapse — whichever comes first.
    /// On timeout we *cancel `op`* (URLSession data tasks honor cancellation),
    /// which lets `await op.value` return cleanly so the wrapping task group
    /// can conclude. Without the explicit cancel, the group would block on
    /// `op.value` (which is itself non-cancellable) and the UI would hang on
    /// "Finishing up…" forever.
    private func raceWithTimeout<R>(
        _ op: Task<R, Never>,
        seconds: TimeInterval,
        label: String
    ) async {
        let timeoutNs = UInt64(seconds * 1_000_000_000)
        let timer = Task { try? await Task.sleep(nanoseconds: timeoutNs) }
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { _ = await op.value; return true }
            group.addTask { await timer.value; return false }
            if let finishedFirst = await group.next() {
                if !finishedFirst {
                    recLog.warning("\(label, privacy: .public) timed out after \(seconds)s — cancelling op")
                    op.cancel()
                }
            }
            group.cancelAll()
        }
        timer.cancel()
    }

    public func cancelAndDiscard() async {
        await stop(save: false)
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
