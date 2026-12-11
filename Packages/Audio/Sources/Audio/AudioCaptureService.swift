import Foundation
@preconcurrency import AVFoundation
import OSLog

private let captureLog = Logger(subsystem: "com.collabute.mobile", category: "Capture")

/// Captures microphone audio, converts to mono Float32 at `sampleRate`, and
/// publishes 500 ms chunks through an `AsyncStream`.
///
/// - `.playAndRecord` / `.voiceChat` with Bluetooth, so AirPods and car
///   microphones work; `.mixWithOthers` so starting a recording doesn't stop
///   whatever else is playing.
/// - An interruption (call, Siri, alarm) pauses; when it ends with
///   `.shouldResume` capture picks up again, otherwise `events()` says the
///   user has to resume.
/// - A route or engine configuration change reinstalls the tap for the new
///   input format; a media services reset rebuilds the engine.
/// - Every transition is reported on `events()` so the UI never says
///   "Recording" while nothing is captured.
public actor AudioCaptureService {

    public enum CaptureError: Error, Sendable {
        case permissionDenied
        case engineStartFailed(String)
        case converterSetupFailed
        case sessionActivationFailed(String)
    }

    public enum State: Equatable, Sendable {
        case idle, running, paused, failed
    }

    /// What happened to a running capture.
    public enum Event: Equatable, Sendable {
        /// Another app or a call took the microphone.
        case interrupted
        /// Capture is running again after an interruption or a rebuild.
        case resumed
        /// The interruption ended but iOS didn't hand the microphone back by
        /// itself; `resume()` tries again.
        case needsResume
        /// The microphone can't be brought back.
        case failed(String)
    }

    // `sampleRate` is set in init and never mutated, so it's safe to read
    // from any actor; RecordingSession uses it to decide whether to rebuild
    // the capture service when the user toggles hi-fi mode.
    public nonisolated let sampleRate: Double
    public let channels: AVAudioChannelCount = 1
    public let chunkDurationSeconds: Double = 0.5

    public private(set) var state: State = .idle
    private var engine: AVAudioEngine?
    private let processor: BufferProcessor
    private var eventContinuation: AsyncStream<Event>.Continuation?
    /// Paused by an interruption rather than by the user.
    private var pausedBySystem = false

    private var observers: [NSObjectProtocol] = []

    public init(sampleRate: Double = 16_000) {
        self.sampleRate = sampleRate
        self.processor = BufferProcessor(
            sampleRate: sampleRate,
            channels: 1,
            samplesPerChunk: Int(sampleRate * 0.5)
        )
    }

    // MARK: - Permission

    public nonisolated static func requestMicrophonePermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    public nonisolated static func currentPermission() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    // MARK: - Public API

    public func chunks() -> AsyncStream<AudioChunkPayload> {
        processor.makeStream()
    }

    /// Normalized 0…1 level per input buffer, for a live meter.
    public func levels() -> AsyncStream<Double> {
        processor.makeLevelStream()
    }

    public func events() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(8))
        eventContinuation?.finish()
        eventContinuation = continuation
        return stream
    }

    public func start(meetingId: String) async throws {
        guard state == .idle || state == .failed else {
            captureLog.info("start ignored, state \(String(describing: self.state), privacy: .public)")
            return
        }
        if Self.currentPermission() != .granted {
            guard await Self.requestMicrophonePermission() else { throw CaptureError.permissionDenied }
        }

        processor.reset(meetingId: meetingId)
        do {
            try configureAudioSession()
            try installTapAndStart()
        } catch {
            teardownEngine()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            captureLog.error("capture start failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        installObservers()
        pausedBySystem = false
        state = .running
        captureLog.info("capture started at \(self.sampleRate) Hz, input \(AVAudioSession.sharedInstance().currentRoute.inputs.first?.portType.rawValue ?? "none", privacy: .public)")
    }

    public func pause() {
        guard state == .running else { return }
        engine?.pause()
        pausedBySystem = false
        state = .paused
    }

    public func resume() throws {
        guard state == .paused || state == .failed else { return }
        do {
            try configureAudioSession()
            if engineHasTap, let engine {
                try engine.start()
            } else {
                try installTapAndStart()
            }
        } catch let error as CaptureError {
            throw error
        } catch {
            throw CaptureError.engineStartFailed(error.localizedDescription)
        }
        pausedBySystem = false
        state = .running
        eventContinuation?.yield(.resumed)
    }

    /// Stops capture and ends the chunk stream after the last (partial) chunk.
    public func stop() {
        guard state != .idle || !observers.isEmpty else { return }
        captureLog.info("capture stop")
        removeObservers()
        teardownEngine()
        processor.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .idle
        eventContinuation?.finish()
        eventContinuation = nil
    }

    // MARK: - Session and engine

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            #if os(watchOS)
            // Pure `.record` avoids HFP/output routing loops on watchOS so the
            // Watch microphone reliably delivers live non-zero buffers.
            try session.setCategory(.record, mode: .default, options: [])
            #else
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetoothHFP, .defaultToSpeaker, .mixWithOthers]
            )
            try? session.setPreferredSampleRate(sampleRate)
            try? session.setPreferredIOBufferDuration(0.02)
            #endif
            try session.setActive(true)
        } catch {
            throw CaptureError.sessionActivationFailed(error.localizedDescription)
        }
    }

    private var engineHasTap = false

    private func installTapAndStart() throws {
        // Create AVAudioEngine AFTER AVAudioSession is active so `inputNode`
        // binds to the real hardware microphone format (critical on watchOS).
        let activeEngine = engine ?? AVAudioEngine()
        engine = activeEngine

        let inputNode = activeEngine.inputNode
        let rawInput = inputNode.inputFormat(forBus: 0)
        let inputFormat = (rawInput.sampleRate > 0 && rawInput.channelCount > 0)
            ? rawInput
            : inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: false
              ),
              let tap = processor.makeTapHandler(input: inputFormat, output: outputFormat) else {
            throw CaptureError.converterSetupFailed
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4_096, format: inputFormat, block: tap)
        engineHasTap = true
        activeEngine.prepare()
        do {
            try activeEngine.start()
        } catch {
            throw CaptureError.engineStartFailed(error.localizedDescription)
        }
    }

    private func teardownEngine() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        engineHasTap = false
    }

    // MARK: - Observers

    private func installObservers() {
        removeObservers()
        let nc = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: nil
        ) { [weak self] notification in
            let info = notification.userInfo ?? [:]
            let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { await self?.handleInterruption(rawType: rawType, rawOptions: rawOptions) }
        })
        observers.append(nc.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: nil
        ) { [weak self] notification in
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { await self?.handleRouteChange(rawReason: rawReason) }
        })
        if let engine {
            observers.append(nc.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                Task { await self?.rebuildIfNeeded(reason: "configuration change") }
            })
        }
        observers.append(nc.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil
        ) { [weak self] _ in
            Task { await self?.handleMediaServicesReset() }
        })
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func handleInterruption(rawType: UInt?, rawOptions: UInt?) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            guard state == .running else { return }
            captureLog.info("capture interrupted")
            engine?.pause()
            pausedBySystem = true
            state = .paused
            eventContinuation?.yield(.interrupted)
        case .ended:
            guard state == .paused, pausedBySystem else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions ?? 0)
            guard options.contains(.shouldResume) else {
                eventContinuation?.yield(.needsResume)
                return
            }
            do {
                try resume()
                captureLog.info("capture resumed after interruption")
            } catch {
                captureLog.error("resume after interruption failed: \(error.localizedDescription, privacy: .public)")
                eventContinuation?.yield(.needsResume)
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(rawReason: UInt?) {
        guard let rawReason, let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange, .wakeFromSleep:
            rebuildIfNeeded(reason: "route change \(rawReason)")
        default:
            break
        }
    }

    /// Reinstalls the tap when the engine stopped or the input format moved
    /// under it (AirPods connecting or disconnecting, a headset plugged in).
    private func rebuildIfNeeded(reason: String) {
        guard state == .running else { return }
        if engine?.isRunning == true, engineHasTap { return }
        captureLog.info("capture rebuild: \(reason, privacy: .public)")
        teardownEngine()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try installTapAndStart()
        } catch {
            captureLog.error("capture rebuild failed: \(error.localizedDescription, privacy: .public)")
            state = .failed
            eventContinuation?.yield(.failed("The microphone stopped (\(AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "no input")). Tap resume to try again."))
        }
    }

    /// The media server restarted: every engine and session setting is gone.
    private func handleMediaServicesReset() {
        guard state == .running || state == .paused else { return }
        let wasRunning = state == .running
        captureLog.error("media services were reset")
        removeObservers()
        engineHasTap = false
        engine = nil
        guard wasRunning else {
            state = .paused
            eventContinuation?.yield(.needsResume)
            return
        }
        do {
            try configureAudioSession()
            try installTapAndStart()
            installObservers()
            eventContinuation?.yield(.resumed)
        } catch {
            state = .failed
            eventContinuation?.yield(.failed("The microphone stopped after an audio system reset. Tap resume to try again."))
        }
    }
}
