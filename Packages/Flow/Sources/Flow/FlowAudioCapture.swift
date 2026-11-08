import AVFoundation
import Foundation

/// Microphone capture for Flow: 24 kHz mono 16-bit PCM, the format desktop
/// Flow streams (`VOICE_TRANSCRIPTION_SAMPLE_RATE`). Chunks arrive on
/// `chunks` in order; `level` is a rough 0…1 loudness for the UI.
final class FlowAudioCapture: @unchecked Sendable {
    let chunks: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation

    private let engine = AVAudioEngine()
    private let outFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(FlowTranscriptionStream.sampleRate),
        channels: 1,
        interleaved: true
    )!
    // Only touched on the audio thread after `start()`.
    private var converter: AVAudioConverter?
    #if DEBUG
    private var fileFeeder: Task<Void, Never>?
    #endif
    private let levelLock = NSLock()
    private var _level: Float = 0

    var level: Float {
        levelLock.lock(); defer { levelLock.unlock() }
        return _level
    }

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        chunks = stream
        self.continuation = continuation
    }

    func start() throws {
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
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)

        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw FlowError.microphoneUnavailable
        }
        self.converter = converter
        input.installTap(onBus: 0, bufferSize: 2_048, format: inFormat) { [weak self] buffer, _ in
            self?.convert(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        #if DEBUG
        if let fileFeeder {
            fileFeeder.cancel()
            continuation.finish()
            return
        }
        #endif
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }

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
        var peak: Int32 = 0
        for i in 0..<count { peak = max(peak, abs(Int32(samples[i]))) }
        levelLock.lock()
        _level = min(1, Float(peak) / 16_000)
        levelLock.unlock()

        continuation.yield(Data(bytes: samples, count: count * MemoryLayout<Int16>.size))
    }
}

enum FlowError: LocalizedError {
    case microphoneUnavailable
    case microphoneDenied
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .microphoneUnavailable: return "The microphone isn't available right now."
        case .microphoneDenied: return "Collabute needs the microphone. Turn it on in Settings › Collabute."
        case .notSignedIn: return "Sign in to Collabute to use Flow."
        }
    }
}
