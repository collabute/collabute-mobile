import Foundation
import SwiftUI
import Observation
import Audio
import Networking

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
            let client = AudioStreamClient(wsBaseURL: wsBaseURL, token: token, meetingId: meeting.id)
            streamClient = client
            await client.connect()

            // Pump capture chunks → stream client
            let chunkStream = await captureService.chunks()
            chunkPumpTask = Task { [weak self] in
                for await chunk in chunkStream {
                    guard !Task.isCancelled else { break }
                    await MainActor.run { self?.streamClient?.sendChunk(chunk) }
                }
            }
            // Pump transcripts from stream client
            let transcriptStream = client.transcripts()
            transcriptPumpTask = Task { [weak self] in
                for await segment in transcriptStream {
                    guard !Task.isCancelled else { break }
                    await MainActor.run { self?.handleTranscript(segment) }
                }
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
        guard state != .stopping, state != .idle, !state.isFailure else { return }
        state = .stopping

        await captureService.stop()
        chunkPumpTask?.cancel(); chunkPumpTask = nil
        transcriptPumpTask?.cancel(); transcriptPumpTask = nil
        stopTicking()

        if let client = streamClient {
            await client.finishAndDisconnect()
            streamClient = nil
        }

        if save, let id = meetingId {
            do { _ = try await api.endMeeting(id: id) } catch { /* non-fatal */ }
            state = .finished(meetingId: id)
        } else {
            state = .idle
            meetingId = nil
            startedAt = nil
            elapsed = 0
        }
    }

    public func cancelAndDiscard() async {
        await stop(save: false)
    }

    // MARK: - Transcript rolling

    private func handleTranscript(_ segment: LiveTranscriptSegment) {
        // Keep only the last two lines (mockup shows 2 max).
        if let last = latestTranscripts.last, last.id == segment.id {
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
