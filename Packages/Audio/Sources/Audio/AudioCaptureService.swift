import Foundation
@preconcurrency import AVFoundation
import OSLog

private let captureLog = Logger(subsystem: "com.collabute.mobile", category: "Capture")

/// Captures microphone audio, converts to 16 kHz mono Float32, chunks it every
/// 500 ms, and publishes chunks via an `AsyncStream`.
///
/// **Pipeline**
/// 1. `AVAudioEngine` input-node tap emits hardware-format `AVAudioPCMBuffer`.
/// 2. `AVAudioConverter` resamples to 16 kHz mono Float32.
/// 3. A lock-protected accumulator collects samples until `samplesPerChunk`
///    (8 000 for 500 ms @ 16 kHz), then publishes a chunk.
///
/// **Hardening**
/// - `.playAndRecord` / `.voiceChat` with Bluetooth + speaker + mixWithOthers.
/// - Session interruption → pause; ended-shouldResume → resume.
/// - Route change (headphones (un)plugged) → tap reinstalled with new format.
/// - `AVAudioEngineConfigurationChange` → converter rebuilt in place.
/// - Safe to call `start/stop` repeatedly; state transitions actor-serialised.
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

    // MARK: - Configuration

    // `sampleRate` is set in init and never mutated, so it's safe to read
    // from any actor — used by RecordingSession to decide whether to rebuild
    // the capture service when the user toggles hi-fi mode.
    public nonisolated let sampleRate: Double
    public let channels: AVAudioChannelCount = 1
    public let chunkDurationSeconds: Double = 0.5
    private var samplesPerChunk: Int { Int(sampleRate * chunkDurationSeconds) }

    // MARK: - State

    public private(set) var state: State = .idle
    private let engine = AVAudioEngine()
    private let processor: BufferProcessor

    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?

    public init(sampleRate: Double = 16_000) {
        self.sampleRate = sampleRate
        // samplesPerChunk = sampleRate * 0.5s chunk window.
        self.processor = BufferProcessor(
            sampleRate: sampleRate,
            channels: 1,
            samplesPerChunk: Int(sampleRate * 0.5)
        )
    }

    // MARK: - Permission

    public nonisolated static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    public nonisolated static func currentPermission() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    // MARK: - Public API

    public func chunks() -> AsyncStream<AudioChunkPayload> {
        processor.makeStream()
    }

    /// Normalized 0…1 RMS level per input buffer. Use to drive a live waveform.
    public func levels() -> AsyncStream<Double> {
        processor.makeLevelStream()
    }

    public func start(meetingId: String) async throws {
        guard state != .running else {
            captureLog.info("start ignored — already running")
            return
        }
        let permName: String = {
            switch Self.currentPermission() {
            case .denied: return "denied"
            case .granted: return "granted"
            case .undetermined: return "undetermined"
            @unknown default: return "unknown"
            }
        }()
        captureLog.info("start meeting=\(meetingId, privacy: .public) permission=\(permName, privacy: .public)")

        if Self.currentPermission() != .granted {
            captureLog.info("requesting mic permission (current=\(permName, privacy: .public))")
            let granted = await Self.requestMicrophonePermission()
            captureLog.info("mic permission result granted=\(granted)")
            if !granted { throw CaptureError.permissionDenied }
        }

        processor.reset(meetingId: meetingId)
        do {
            try configureAudioSession()
            captureLog.info("audio session active sampleRate=\(AVAudioSession.sharedInstance().sampleRate) input=\(AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "none", privacy: .public)")
        } catch {
            captureLog.error("configureAudioSession failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        do {
            try rebuildTapAndStart()
            installObservers()
            captureLog.info("engine started running=\(self.engine.isRunning) inputFormat=\(self.engine.inputNode.outputFormat(forBus: 0).debugDescription, privacy: .public)")
        } catch {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            removeObservers()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            captureLog.error("rebuildTapAndStart failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        state = .running
    }

    public func pause() {
        guard state == .running else { return }
        engine.pause()
        state = .paused
    }

    public func resume() throws {
        guard state == .paused else { return }
        do { try engine.start() }
        catch { throw CaptureError.engineStartFailed(error.localizedDescription) }
        state = .running
    }

    public func stop() {
        guard state != .idle || interruptionObserver != nil || routeObserver != nil || configObserver != nil else { return }
        captureLog.info("stop")
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        processor.finish()
        removeObservers()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .idle
    }

    // MARK: - Session

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetoothHFP, .defaultToSpeaker, .mixWithOthers]
            )
            try session.setPreferredSampleRate(sampleRate)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw CaptureError.sessionActivationFailed(error.localizedDescription)
        }
    }

    // MARK: - Tap lifecycle

    private func rebuildTapAndStart() throws {
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw CaptureError.converterSetupFailed
        }

        processor.updateFormats(input: inputFormat, output: outputFormat, converter: converter)

        inputNode.removeTap(onBus: 0)
        // Latch logged via the processor's first-buffer hook (set in process()),
        // so we don't have to mutate captured state from the audio-thread closure.
        processor.armFirstBufferLog()
        inputNode.installTap(onBus: 0, bufferSize: 4_096, format: inputFormat) {
            [processor] buffer, _ in
            processor.process(buffer)
        }

        engine.prepare()
        do { try engine.start() }
        catch {
            captureLog.error("engine.start() failed: \(error.localizedDescription, privacy: .public)")
            throw CaptureError.engineStartFailed(error.localizedDescription)
        }
    }

    // MARK: - Observers

    private func installObservers() {
        let nc = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        interruptionObserver = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session, queue: .main
        ) { [weak self] notification in
            // Extract the Sendable fields synchronously before hopping actors.
            let info = notification.userInfo ?? [:]
            let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt
            guard let self else { return }
            Task { await self.handleInterruption(rawType: rawType, rawOptions: rawOptions) }
        }

        routeObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.handleRouteChange() }
        }

        configObserver = nc.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.handleRouteChange() }
        }
    }

    private func removeObservers() {
        let nc = NotificationCenter.default
        [interruptionObserver, routeObserver, configObserver]
            .compactMap { $0 }
            .forEach(nc.removeObserver)
        interruptionObserver = nil; routeObserver = nil; configObserver = nil
    }

    private func handleInterruption(rawType: UInt?, rawOptions: UInt?) async {
        guard let raw = rawType, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if state == .running { pause() }
        case .ended:
            if let rawOptions {
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                if options.contains(.shouldResume), state == .paused {
                    try? resume()
                }
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange() async {
        guard state == .running else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        do { try rebuildTapAndStart() }
        catch { state = .failed }
    }
}
