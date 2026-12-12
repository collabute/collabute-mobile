import Audio
import AVFoundation
import FlowCore
import Foundation
import MeetingsCore
import Networking
import Observation
import os
import WatchKit
import WatchSync

private let watchRecLog = Logger(subsystem: "com.collabute.mobile.watchkitapp", category: "recording")

/// Full-parity meeting recorder for Apple Watch using pure HTTPS REST:
/// - Creates ad-hoc (`quickStart`) or calendar-linked (`startMeeting(for:)`)
///   meetings using `MeetingsAPI`.
/// - Captures 16 kHz mono Float32 audio with `AudioCaptureService` (background
///   audio mode keeps capture running when the wrist lowers).
/// - Batches 500 ms frames into 2.5 s chunks and uploads them durably over
///   HTTPS (`POST /api/meetings/:id/audio/chunks`) with idempotent sequence
///   numbers and an offline retry buffer — completely bypassing watchOS
///   WebSocket NECP kernel restrictions while feeding live real-time
///   transcription on the server.
/// - Polls `GET /api/meetings/:id/transcript` over HTTPS to show live
///   transcript lines on the wrist.
/// - On Stop, flushes every remaining audio chunk before ending the meeting
///   (`POST /api/meetings/:id/end`), triggering AI summary, action items,
///   and tasks identically to iOS & Desktop.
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
        case uploading(pendingSeconds: Double)
        case reconnecting(heldSeconds: Double)
        case losingAudio
        case transcriptionOff
    }

    private struct PendingBatch {
        let sequenceNumber: Int
        let rawFloat32Data: Data
        let samples: Int
        let sampleRate: Int
        let startTime: Double
        let endTime: Double
        let duration: Double
        let timestampMs: Int
    }

    private(set) var state: State = .idle
    private(set) var meetingId: String?
    private(set) var meetingTitle = "New Meeting"
    private(set) var startedAt: Date?
    private(set) var activeSince: Date?
    private var accumulated: TimeInterval = 0
    private(set) var liveSegments: [TranscriptSegmentResponse] = []
    private(set) var audioLevel: Double = 0
    /// Recent loudness, oldest first, for the scrolling waveform.
    private(set) var levels: [Float] = Array(repeating: 0, count: 40)
    private(set) var uploadedSeconds: Double = 0
    private(set) var capturedSeconds: Double = 0
    private(set) var hasReceivedMicAudio = false
    var needsVoiceConsent = false

    var elapsed: TimeInterval {
        accumulated + (activeSince.map { Date.now.timeIntervalSince($0) } ?? 0)
    }

    var delivery: Delivery {
        guard activeOptions.autoTranscribe else { return .transcriptionOff }
        if state == .preparing { return .connecting }
        if lostBatches > 0 { return .losingAudio }
        let held = pendingQueue.reduce(0.0) { $0 + $1.duration }
        if consecutiveUploadFailures > 0 {
            return .reconnecting(heldSeconds: held)
        }
        if uploadedSeconds > 0 {
            return .live
        }
        if held > 0 {
            return .uploading(pendingSeconds: held)
        }
        return .connecting
    }

    private let sessionManager: WatchSessionManager
    private var captureService: AudioCaptureService?
    private var activeOptions = WatchRecordingOptions()
    private var calendarEvent: CalendarEvent?
    private var lease: MicrophoneArbiter.Lease?
    private var startAttempt: UUID?

    private var chunkPumpTask: Task<Void, Never>?
    private var uploadTask: Task<Void, Never>?
    private var transcriptPollTask: Task<Void, Never>?
    private var levelPumpTask: Task<Void, Never>?
    private var eventPumpTask: Task<Void, Never>?

    // Batch assembly & reliable upload queue
    private var stagingData = Data()
    private var stagingSamples = 0
    private var stagingDuration: Double = 0
    private var stagingStartTime: Double = 0
    private var stagingSampleRate = 16_000
    private var nextSequenceNumber = 0
    private var audioTimelineSeconds: Double = 0
    private var pendingQueue: [PendingBatch] = []
    private var consecutiveUploadFailures = 0
    private var lostBatches = 0

    /// How chunks travel. μ-law 8 kHz is ~11 KB/s in base64 against ~85 KB/s
    /// for Float32, which is what lets a Watch on Bluetooth keep up live.
    private enum WireFormat { case muLaw, float32 }
    /// Probed once per launch: servers before the μ-law release store the
    /// chunk but never stream it live, so we fall back to Float32 for them.
    private static var wireFormat: WireFormat = .muLaw
    private static var wireFormatConfirmed = false

    /// 2.5 seconds per HTTPS upload (~20 KB μ-law, ~160 KB Float32).
    private static let targetBatchSeconds: Double = 2.5
    /// Hold up to ~3 minutes (72 × 2.5 s) offline before dropping oldest.
    private static let maxQueuedBatches = 72
    private static let stopFlushDeadline: Duration = .seconds(15)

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
        resetRecordingMetrics()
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
        // Always capture 16 kHz mono on Apple Watch for compact, fast HTTPS
        // uploads and crisp speech transcription.
        let targetRate: Double = 16_000
        stagingSampleRate = Int(targetRate)

        guard await microphoneAccess() else {
            guard startAttempt == attempt else { return }
            failStart("Allow Microphone access in Watch Settings.")
            return
        }
        guard startAttempt == attempt else { return }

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

        let capture = AudioCaptureService(sampleRate: targetRate)
        captureService = capture

        let chunks = await capture.chunks()
        let levels = await capture.levels()
        let events = await capture.events()

        if options.autoTranscribe {
            chunkPumpTask = Task { [weak self] in
                for await chunk in chunks {
                    self?.ingestChunk(chunk)
                }
            }
            startTranscriptPolling(meetingId: meeting.id)
        }

        levelPumpTask = Task { [weak self] in
            for await level in levels {
                self?.audioLevel = level
                self?.pushLevel(level)
                if level > 0.01 {
                    self?.hasReceivedMicAudio = true
                }
            }
        }
        eventPumpTask = Task { [weak self] in
            for await event in events {
                self?.handleCaptureEvent(event)
            }
        }

        do {
            try await capture.start(meetingId: meeting.id)
        } catch {
            watchRecLog.error("watch capture start failed: \(error.localizedDescription, privacy: .public)")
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
        flushStagingIntoQueue()
        scheduleUploader()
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

    // MARK: - Chunk Batching & HTTPS Upload

    private func ingestChunk(_ payload: AudioChunkPayload) {
        guard let raw = Data(base64Encoded: payload.data), !raw.isEmpty else { return }
        hasReceivedMicAudio = true
        capturedSeconds += payload.duration

        if stagingSamples == 0 {
            stagingStartTime = audioTimelineSeconds
            stagingSampleRate = payload.sampleRate
        }
        stagingData.append(raw)
        stagingSamples += payload.samples
        stagingDuration += payload.duration
        audioTimelineSeconds += payload.duration

        if stagingDuration >= Self.targetBatchSeconds {
            flushStagingIntoQueue()
            scheduleUploader()
        }
    }

    private func flushStagingIntoQueue() {
        guard stagingSamples > 0, !stagingData.isEmpty, stagingDuration > 0 else { return }
        let start = stagingStartTime
        let end = max(start + stagingDuration, start + 0.01)
        let batch = PendingBatch(
            sequenceNumber: nextSequenceNumber,
            rawFloat32Data: stagingData,
            samples: stagingSamples,
            sampleRate: stagingSampleRate,
            startTime: start,
            endTime: end,
            duration: end - start,
            timestampMs: Int(Date().timeIntervalSince1970 * 1000)
        )
        nextSequenceNumber += 1
        stagingData = Data()
        stagingSamples = 0
        stagingDuration = 0

        pendingQueue.append(batch)
        if pendingQueue.count > Self.maxQueuedBatches {
            pendingQueue.removeFirst(pendingQueue.count - Self.maxQueuedBatches)
            lostBatches += 1
        }
    }

    private func scheduleUploader() {
        guard uploadTask == nil, !pendingQueue.isEmpty, let id = meetingId else { return }
        let api = sessionManager.meetingsAPI!
        uploadTask = Task { [weak self] in
            defer { self?.uploadTask = nil }
            while let self, !Task.isCancelled, let batch = self.pendingQueue.first {
                let format = Self.wireFormat
                let body = Self.uploadBody(for: batch, format: format)
                do {
                    let response = try await api.uploadAudioChunk(meetingId: id, body: body)
                    if format == .muLaw, !Self.wireFormatConfirmed {
                        if response.status == "TRANSCRIBED" {
                            Self.wireFormatConfirmed = true
                        } else {
                            // Older server: stored, not streamed. Resend this
                            // sequence as Float32 so it's transcribed live.
                            watchRecLog.notice("server has no live μ-law; falling back to Float32")
                            Self.wireFormat = .float32
                            Self.wireFormatConfirmed = true
                            continue
                        }
                    }
                    if self.pendingQueue.first?.sequenceNumber == batch.sequenceNumber {
                        self.pendingQueue.removeFirst()
                    }
                    self.uploadedSeconds += batch.duration
                    self.consecutiveUploadFailures = 0
                } catch {
                    self.consecutiveUploadFailures += 1
                    watchRecLog.warning("watch chunk #\(batch.sequenceNumber) upload failed: \(error.localizedDescription, privacy: .public)")
                    if format == .muLaw, !Self.wireFormatConfirmed, case APIError.server(status: 400, _) = error {
                        self.consecutiveUploadFailures = 0
                        Self.wireFormat = .float32
                        Self.wireFormatConfirmed = true
                        continue
                    }
                    if !MeetingEndRetry.shouldRetry(after: error) {
                        // Drop permanently rejected chunk so subsequent ones can still land.
                        if self.pendingQueue.first?.sequenceNumber == batch.sequenceNumber {
                            self.pendingQueue.removeFirst()
                        }
                        self.lostBatches += 1
                        continue
                    }
                    let delaySeconds = min(5, 1 << min(self.consecutiveUploadFailures - 1, 2))
                    try? await Task.sleep(for: .seconds(delaySeconds))
                }
            }
        }
    }

    private static func uploadBody(for batch: PendingBatch, format: WireFormat) -> MeetingsAPI.AudioChunkUploadBody {
        if format == .muLaw, batch.sampleRate == 16_000 || batch.sampleRate == 8_000 {
            let encoded = muLaw8k(fromFloat32: batch.rawFloat32Data, sampleRate: batch.sampleRate)
            return MeetingsAPI.AudioChunkUploadBody(
                sequenceNumber: batch.sequenceNumber,
                data: encoded.base64EncodedString(),
                mimeType: "audio/x-mulaw",
                duration: batch.duration,
                startTime: batch.startTime,
                endTime: batch.endTime,
                source: "microphone",
                timestamp: batch.timestampMs,
                sampleRate: 8_000,
                channels: 1,
                samples: encoded.count
            )
        }
        return MeetingsAPI.AudioChunkUploadBody(
            sequenceNumber: batch.sequenceNumber,
            data: batch.rawFloat32Data.base64EncodedString(),
            mimeType: "audio/x-float32",
            duration: batch.duration,
            startTime: batch.startTime,
            endTime: batch.endTime,
            source: "microphone",
            timestamp: batch.timestampMs,
            sampleRate: batch.sampleRate,
            channels: 1,
            samples: batch.samples
        )
    }

    /// 16 kHz (or 8 kHz) Float32 to 8 kHz G.711 μ-law. Halving the rate uses a
    /// [1 2 1]/4 low-pass so speech above 4 kHz doesn't alias into the band.
    nonisolated static func muLaw8k(fromFloat32 data: Data, sampleRate: Int) -> Data {
        let floats: [Float] = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        func pcm(_ value: Float) -> Int16 {
            Int16(clamping: Int((max(-1, min(1, value)) * 32767).rounded()))
        }
        if sampleRate == 8_000 {
            return Data(floats.map { FlowAPI.muLaw(pcm($0)) })
        }
        var out = Data(count: floats.count / 2)
        out.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in 0..<bytes.count {
                let center = i * 2
                let previous = center > 0 ? floats[center - 1] : floats[center]
                let next = center + 1 < floats.count ? floats[center + 1] : floats[center]
                bytes[i] = FlowAPI.muLaw(pcm((previous + 2 * floats[center] + next) / 4))
            }
        }
        return out
    }

    private func startTranscriptPolling(meetingId: String) {
        transcriptPollTask?.cancel()
        let api = sessionManager.meetingsAPI!
        transcriptPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled, self.state == .recording || self.state == .paused else { return }
                guard self.uploadedSeconds > 0 else { continue }
                if let response = try? await api.transcript(id: meetingId), !response.segments.isEmpty {
                    self.liveSegments = response.segments
                }
            }
        }
    }

    /// The newest transcript text, for the one live line on the wrist.
    var liveText: String {
        #if DEBUG
        if let debugLiveText { return debugLiveText }
        #endif
        return liveSegments.suffix(2).map(\.text).joined(separator: " ")
    }

    #if DEBUG
    private var debugLiveText: String?

    /// Simulator screenshots: `CB_DEV_WATCH_REC_STATE=recording|paused|reconnecting|stopping|finished|failed`.
    func applyDebugState(_ name: String) {
        accumulated = 754
        meetingId = "debug"
        meetingTitle = "Design review"
        uploadedSeconds = 30
        levels = (0..<levels.count).map { i in Float(0.25 + 0.6 * abs(sin(Double(i) * 0.7))) }
        debugLiveText = "so the plan is to ship the watch build on Thursday and test meetings first"
        switch name {
        case "recording": state = .recording; activeSince = .now
        case "paused": state = .paused
        case "reconnecting": state = .recording; activeSince = .now; consecutiveUploadFailures = 2
        case "stopping": state = .stopping
        case "finished": state = .finished(meetingId: "debug", title: meetingTitle)
        default: state = .failed("Couldn't start the Watch microphone.")
        }
    }
    #endif

    private func pushLevel(_ level: Double) {
        guard state == .recording else { return }
        levels.removeFirst()
        // Capture reports -50…0 dBFS as 0…1; show -55…-15 dBFS like Flow so
        // speech fills the bars and room noise stays low.
        let dbfs = level * 50 - 50
        levels.append(Float(min(1, max(0, (dbfs + 55) / 40))))
    }

    // MARK: - Internals

    private func resetRecordingMetrics() {
        accumulated = 0
        activeSince = nil
        startedAt = nil
        audioLevel = 0
        levels = Array(repeating: 0, count: levels.count)
        liveSegments = []
        uploadedSeconds = 0
        capturedSeconds = 0
        hasReceivedMicAudio = false
        stagingData = Data()
        stagingSamples = 0
        stagingDuration = 0
        stagingStartTime = 0
        nextSequenceNumber = 0
        audioTimelineSeconds = 0
        pendingQueue = []
        consecutiveUploadFailures = 0
        lostBatches = 0
    }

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
        transcriptPollTask?.cancel()
        transcriptPollTask = nil

        if let capture = captureService {
            await capture.stop()
            captureService = nil
        }
        await chunkPumpTask?.value
        chunkPumpTask = nil
        levelPumpTask?.cancel(); levelPumpTask = nil
        eventPumpTask?.cancel(); eventPumpTask = nil

        if save, activeOptions.autoTranscribe {
            flushStagingIntoQueue()
            scheduleUploader()
            // Wait up to 15s for the final audio batch(es) to finish uploading before ending.
            let deadline = ContinuousClock.now + Self.stopFlushDeadline
            while !pendingQueue.isEmpty, ContinuousClock.now < deadline {
                if uploadTask == nil { scheduleUploader() }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }

        uploadTask?.cancel()
        uploadTask = nil
        pendingQueue = []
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
        cancelAllTasks()
        pendingQueue = []
        releaseResources()
        await Self.discardMeeting(meetingId, api: sessionManager.meetingsAPI)
    }

    private func failStart(_ message: String) {
        startAttempt = nil
        if let capture = captureService {
            Task { await capture.stop() }
            captureService = nil
        }
        cancelAllTasks()
        pendingQueue = []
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

    private func cancelAllTasks() {
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        uploadTask?.cancel(); uploadTask = nil
        transcriptPollTask?.cancel(); transcriptPollTask = nil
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
}
