import AVFoundation
import Foundation

/// Obvee's audio: the microphone with iOS echo cancellation (voice processing),
/// sent to the model as 16 kHz PCM16 mono, and the model's 24 kHz PCM16 mono
/// played through the same engine, so the canceller knows what it's playing.
/// Desktop's formats: FLOW_LIVE_INPUT_RATE 16 000, FLOW_LIVE_OUTPUT_RATE 24 000.
final class ObveeAudio: @unchecked Sendable {
    static let inputRate = 16_000.0
    static let outputRate = 24_000.0

    let frames: AsyncStream<Data>
    private let frameContinuation: AsyncStream<Data>.Continuation

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let sendFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: inputRate, channels: 1, interleaved: true)!
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: outputRate, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?

    private let lock = NSLock()
    private var scheduled = 0
    private var playEndsAt = Date.distantPast
    private var _level: Float = 0

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(400))
        frames = stream
        frameContinuation = continuation
    }

    /// True until the queued audio's duration has passed. Timing-based, so a
    /// route change or a missed completion can't leave it stuck.
    var isPlaying: Bool {
        lock.lock(); defer { lock.unlock() }
        return Date.now < playEndsAt
    }

    /// For logs: queued buffers, whether the engine and player run.
    var debugState: String {
        lock.lock(); let n = scheduled; lock.unlock()
        return "scheduled=\(n) engine=\(engine.isRunning) player=\(player.isPlaying) playing=\(Date.now < playEndsAt)"
    }

    var level: Float {
        lock.lock(); defer { lock.unlock() }
        return _level
    }

    /// Called (on any thread) when a call, Siri or a media server reset
    /// takes the audio away; the conversation ends rather than going deaf.
    var onLost: (@Sendable () -> Void)?

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        // voiceChat turns on the voice-processing I/O: echo cancellation and
        // gain control, so Obvee doesn't hear itself on the speaker.
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        do {
            try session.setActive(true)
        } catch let error as NSError where error.code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue {
            // Started from the Action Button with the app in the background:
            // iOS only activates a mixable session there.
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers, .duckOthers])
            try session.setActive(true)
        }

        let input = engine.inputNode
        // Best effort: the simulator has no voice-processing unit.
        do { try input.setVoiceProcessingEnabled(true) } catch { }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // A route change (AirPods, voice processing) stops the engine.
            self?.restart()
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: nil
        ) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue { self?.onLost?() }
        }
        resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil
        ) { [weak self] _ in
            self?.onLost?()
        }
        try startEngine()
    }

    private var configObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var resetObserver: NSObjectProtocol?
    private let restartLock = NSLock()
    private var stopped = false

    /// Taps the current input and starts the engine and player.
    private func startEngine() throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, let converter = AVAudioConverter(from: inFormat, to: sendFormat) else {
            throw ObveeError.connectionFailed
        }
        self.converter = converter
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1_024, format: inFormat) { [weak self] buffer, _ in
            self?.capture(buffer)
        }
        engine.prepare()
        try engine.start()
        if !engine.isRunning { try engine.start() }
        player.play()
    }

    private func restart() {
        restartLock.lock(); defer { restartLock.unlock() }
        guard !stopped else { return }
        engine.stop()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
        } catch {
            onLost?()
        }
        // Whatever was queued was dropped with the old graph.
        lock.lock(); scheduled = 0; playEndsAt = .distantPast; lock.unlock()
    }

    var engineRunning: Bool { engine.isRunning }

    func stop() {
        restartLock.lock(); stopped = true; restartLock.unlock()
        for observer in [configObserver, interruptionObserver, resetObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        frameContinuation.finish()
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Queues model audio (PCM16 little-endian, 24 kHz mono).
    func play(_ pcm: Data) {
        let count = pcm.count / 2
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<count { out[i] = Float(Int16(littleEndian: samples[i])) / 32_768 }
        }
        let duration = Double(count) / Self.outputRate
        lock.lock()
        scheduled += 1
        playEndsAt = max(Date.now, playEndsAt).addingTimeInterval(duration)
        lock.unlock()
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.scheduled = max(0, self.scheduled - 1); self.lock.unlock()
        }
        if !engine.isRunning { restart() }
        if !player.isPlaying { player.play() }
    }

    /// The user cut in: drop what's queued.
    func stopPlayback() {
        player.stop()
        lock.lock(); scheduled = 0; playEndsAt = .distantPast; lock.unlock()
        player.play()
    }

    private func capture(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = sendFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: sendFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        let count = Int(out.frameLength)
        var sum: Float = 0
        for i in 0..<count {
            let v = Float(samples[i]) / 32_768
            sum += v * v
        }
        lock.lock(); _level = min(1, sqrt(sum / Float(count)) * 4); lock.unlock()
        frameContinuation.yield(Data(bytes: samples, count: count * MemoryLayout<Int16>.size))
    }
}
