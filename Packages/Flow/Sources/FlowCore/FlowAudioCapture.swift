import AVFoundation
import Audio
import Foundation

/// Microphone capture for Flow: 24 kHz mono 16-bit PCM, the format desktop
/// Flow streams (`VOICE_TRANSCRIPTION_SAMPLE_RATE`). Chunks arrive on
/// `chunks` in order; `level` is a rough 0…1 loudness for the UI.
public final class FlowAudioCapture: @unchecked Sendable {
    public let chunks: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation

    private var engine: AVAudioEngine?
    public let sampleRate: Int
    private let outFormat: AVAudioFormat
    // Only touched on the audio thread after `start()`.
    private var converter: AVAudioConverter?
    #if DEBUG
    private var fileFeeder: Task<Void, Never>?
    #endif
    private var observers: [NSObjectProtocol] = []
    private let stateLock = NSLock()
    private var stopped = false
    private let levelLock = NSLock()
    private var _level: Float = 0

    public var level: Float {
        levelLock.lock(); defer { levelLock.unlock() }
        return _level
    }

    /// Called (on any thread) when the microphone can't come back, so the
    /// dictation finishes with what it heard.
    public var onLost: (@Sendable () -> Void)?

    public init(sampleRate: Int = FlowTranscriptionStream.sampleRate) {
        self.sampleRate = sampleRate
        self.outFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: true
        )!
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        chunks = stream
        self.continuation = continuation
    }

    public func start() throws {
        #if DEBUG
        // CB_DEV_FLOW_AUDIO_FILE=<path to 24 kHz 16-bit mono WAV> plays a file
        // in place of the microphone, in real time, for simulator tests.
        if let path = ProcessInfo.processInfo.environment["CB_DEV_FLOW_AUDIO_FILE"],
           let data = FileManager.default.contents(atPath: path), data.count > 44 {
            let pcm = data.subdata(in: 44..<data.count)
            let continuation = self.continuation
            fileFeeder = Task.detached {
                let chunk = 4_800 // 100 ms at 24 kHz, 16-bit
                var offset = 0
                while offset < pcm.count, !Task.isCancelled {
                    let end = min(offset + chunk, pcm.count)
                    continuation.yield(pcm.subdata(in: offset..<end))
                    offset = end
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            return
        }
        #endif
        let session = AVAudioSession.sharedInstance()
        #if os(watchOS)
        try session.setCategory(.record, mode: .default, options: [])
        try session.setActive(true)
        #else
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        do {
            try session.setActive(true)
        } catch let error as NSError where error.code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue {
            // From the Action Button the app is in the background, where iOS
            // won't activate a session that interrupts others ('!int'). A
            // mixable one is allowed; it ducks whatever else is playing.
            FlowDiagnostics.note("session can't interrupt from the background; mixing")
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers, .duckOthers])
            try session.setActive(true)
        }
        #endif

        // Create AVAudioEngine AFTER AVAudioSession is active so `inputNode`
        // binds to the real hardware microphone format (critical on watchOS).
        let activeEngine = AVAudioEngine()
        self.engine = activeEngine

        observers = [
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 99
                FlowDiagnostics.note("audio interruption type \(type)")
                // Interruption ended: pick the microphone back up.
                if type == AVAudioSession.InterruptionType.ended.rawValue { self?.restart(reason: "interruption ended") }
            },
            NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 99
                FlowDiagnostics.note("audio route change reason \(reason)")
            },
            // A route change (AirPods switching to their microphone, a headset
            // plugged in) stops the engine and changes the input format.
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: activeEngine, queue: nil) { [weak self] _ in
                self?.restart(reason: "configuration change")
            },
            // The media server restarted: this engine is gone for good.
            NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                FlowDiagnostics.note("media services were reset")
                self?.onLost?()
            },
        ]
        try startEngine()
    }

    /// Taps the current input, converting to mono 16-bit PCM at `sampleRate`.
    private func startEngine() throws {
        guard let activeEngine = engine else { throw FlowError.microphoneUnavailable }
        let input = activeEngine.inputNode
        let rawInput = input.inputFormat(forBus: 0)
        let inFormat = (rawInput.sampleRate > 0 && rawInput.channelCount > 0)
            ? rawInput
            : input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw FlowError.microphoneUnavailable
        }
        input.removeTap(onBus: 0)
        self.converter = converter
        input.installTap(onBus: 0, bufferSize: 2_048, format: inFormat) { [weak self] buffer, _ in
            self?.convert(buffer)
        }
        activeEngine.prepare()
        try activeEngine.start()
        FlowDiagnostics.note("capture started: input \(Int(inFormat.sampleRate)) Hz, \(inFormat.channelCount) ch -> \(sampleRate) Hz")
    }

    private func restart(reason: String) {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !stopped else { return }
        FlowDiagnostics.note("audio restart: \(reason)")
        engine?.stop()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
        } catch {
            FlowDiagnostics.note("audio restart failed: \((error as NSError).domain) \((error as NSError).code)")
            onLost?()
        }
    }

    public func stop() {
        #if DEBUG
        if let fileFeeder {
            fileFeeder.cancel()
            continuation.finish()
            return
        }
        #endif
        stateLock.lock()
        stopped = true
        stateLock.unlock()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let activeEngine = engine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
            engine = nil
        }
        continuation.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }

        do { try converter.convert(buffer, into: out) } catch { return }
        guard out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }

        let count = Int(out.frameLength)
        var peak: Int32 = 0
        for i in 0..<count { peak = max(peak, abs(Int32(samples[i]))) }
        levelLock.lock()
        _level = min(1, Float(peak) / 16_000)
        levelLock.unlock()

        continuation.yield(Data(bytes: samples, count: count * MemoryLayout<Int16>.size))
    }
}

public enum FlowError: LocalizedError {
    case microphoneUnavailable
    case microphoneDenied
    case notSignedIn

    public var errorDescription: String? {
        switch self {
        case .microphoneUnavailable: return "The microphone isn't available right now."
        case .microphoneDenied: return "Collabute needs the microphone. Turn it on in Settings › Collabute."
        case .notSignedIn: return "Sign in to Collabute to use Flow."
        }
    }
}
