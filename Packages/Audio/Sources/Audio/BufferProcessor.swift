import Foundation
@preconcurrency import AVFoundation
import OSLog

private let bufferLog = Logger(subsystem: "com.collabute.mobile", category: "Buffer")

/// Lock-protected, `@unchecked Sendable` processor invoked from the
/// AVAudioEngine real-time tap thread.
///
/// Responsibilities:
/// - Hold the active `AVAudioConverter` + output format
/// - Accumulate Float32 samples until a chunk boundary (500 ms @ 16 kHz)
/// - Emit `AudioChunkPayload` values via an `AsyncStream`
///
/// Called synchronously from the audio thread — no awaiting, no allocating
/// beyond the accumulator's own buffer.
/// Single-call latch for the `AVAudioConverterInputBlock`.
/// The block is `@Sendable` in the Swift 6 importer, so we mark this
/// `@unchecked Sendable` — the latch is used once per `convert(to:)`
/// call on one thread, so the unchecked label is safe.
private final class ProvidedBox: @unchecked Sendable {
    var flag: Bool = false
}

final class BufferProcessor: @unchecked Sendable {
    private let lock = NSLock()
    private let emitQueue = DispatchQueue(label: "com.collabute.mobile.audio-buffer-emit", qos: .userInitiated)

    private let sampleRateOut: Double
    private let channelsOut: AVAudioChannelCount
    private let samplesPerChunk: Int

    private var converter: AVAudioConverter?
    private var outputFormat: AVAudioFormat?
    private var inputFormat: AVAudioFormat?

    private var accumulator: [Float] = []
    private var meetingId: String = ""
    private var sequenceNumber: Int = 0
    private var continuation: AsyncStream<AudioChunkPayload>.Continuation?
    private var levelContinuation: AsyncStream<Double>.Continuation?
    private var firstBufferPending: Bool = false
    private var bufferCallCount: Int = 0

    private struct PendingChunk: Sendable {
        let meetingId: String
        let sequenceNumber: Int
        let samples: [Float]
    }

    init(sampleRate: Double, channels: AVAudioChannelCount, samplesPerChunk: Int) {
        self.sampleRateOut = sampleRate
        self.channelsOut = channels
        self.samplesPerChunk = samplesPerChunk
    }

    // MARK: - Stream

    func makeStream() -> AsyncStream<AudioChunkPayload> {
        AsyncStream(bufferingPolicy: .bufferingNewest(200)) { cont in
            lock.lock()
            continuation?.finish()
            continuation = cont
            lock.unlock()
            cont.onTermination = { [weak self] _ in
                self?.finish()
            }
        }
    }

    /// Normalized 0…1 level per input buffer. High-frequency (60Hz-ish) so
    /// consumers can drive a live waveform without polling.
    func makeLevelStream() -> AsyncStream<Double> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { cont in
            lock.lock()
            levelContinuation?.finish()
            levelContinuation = cont
            lock.unlock()
        }
    }

    // MARK: - Lifecycle

    func reset(meetingId: String) {
        lock.lock(); defer { lock.unlock() }
        self.meetingId = meetingId
        self.sequenceNumber = 0
        self.bufferCallCount = 0
        self.accumulator.removeAll(keepingCapacity: true)
    }

    /// Tells the processor to log the next-arriving audio buffer. Useful for
    /// confirming the AVAudioEngine tap is actually delivering frames.
    func armFirstBufferLog() {
        lock.lock(); defer { lock.unlock() }
        firstBufferPending = true
    }

    func updateFormats(input: AVAudioFormat, output: AVAudioFormat, converter: AVAudioConverter) {
        lock.lock(); defer { lock.unlock() }
        self.inputFormat = input
        self.outputFormat = output
        self.converter = converter
    }

    func finish() {
        lock.lock(); defer { lock.unlock() }
        continuation?.finish()
        continuation = nil
        levelContinuation?.finish()
        levelContinuation = nil
        accumulator.removeAll(keepingCapacity: false)
    }

    // MARK: - Audio thread entry point

    func process(_ inputBuffer: AVAudioPCMBuffer) {
        // Snapshot everything under the lock, do the CPU work outside.
        lock.lock()
        guard let converter = self.converter, let outputFormat = self.outputFormat else {
            lock.unlock()
            bufferLog.warning("process: converter not ready, dropping buffer frames=\(inputBuffer.frameLength)")
            return
        }
        bufferCallCount += 1
        let logFirst = firstBufferPending
        if firstBufferPending { firstBufferPending = false }
        let count = bufferCallCount
        lock.unlock()
        if logFirst {
            bufferLog.info("first buffer received frames=\(inputBuffer.frameLength) format=\(inputBuffer.format.debugDescription, privacy: .public)")
        }
        // Heartbeat every ~1s (12 buffers @ 4096 frames @ ~48kHz)
        if count % 12 == 0 {
            bufferLog.debug("buffer #\(count) frames=\(inputBuffer.frameLength)")
        }

        guard let outputBuffer = convertToOutput(
            inputBuffer: inputBuffer,
            converter: converter,
            outputFormat: outputFormat
        ) else { return }

        guard let channelData = outputBuffer.floatChannelData else { return }
        let frameCount = Int(outputBuffer.frameLength)
        if frameCount == 0 { return }

        // Copy the float samples into the accumulator.
        let samplesPointer = channelData[0]
        let newSamples = UnsafeBufferPointer(start: samplesPointer, count: frameCount)

        // Compute RMS on the fresh samples and normalize so 0 = silence,
        // 1 ≈ loud speech. -30 dBFS as the noise floor gives a usable range
        // for a visual meter without going hot on background hum.
        var sumOfSquares: Float = 0
        for i in 0..<frameCount {
            let s = newSamples[i]
            sumOfSquares += s * s
        }
        let rms = sqrtf(sumOfSquares / Float(frameCount))
        let dbfs = rms > 0 ? 20 * log10f(rms) : -120
        let normalized = max(0, min(1, Double((dbfs + 50) / 50)))  // -50..0 dB → 0..1

        lock.lock()
        accumulator.append(contentsOf: newSamples)
        var pendingChunks: [PendingChunk] = []
        while accumulator.count >= samplesPerChunk {
            let chunkSamples = Array(accumulator.prefix(samplesPerChunk))
            accumulator.removeFirst(samplesPerChunk)

            pendingChunks.append(PendingChunk(
                meetingId: meetingId,
                sequenceNumber: sequenceNumber,
                samples: chunkSamples
            ))
            sequenceNumber += 1
        }
        let streamCont = continuation
        let levelCont = levelContinuation
        lock.unlock()

        if !pendingChunks.isEmpty {
            let chunks = pendingChunks
            let sampleRateOut = self.sampleRateOut
            let channelsOut = self.channelsOut
            emitQueue.async { [sampleRateOut, channelsOut] in
                for chunk in chunks {
                    let payload = Self.makeChunkPayload(
                        from: chunk.samples,
                        meetingId: chunk.meetingId,
                        sequenceNumber: chunk.sequenceNumber,
                        sampleRateOut: sampleRateOut,
                        channelsOut: channelsOut
                    )
                    streamCont?.yield(payload)
                }
            }
        }
        levelCont?.yield(normalized)
    }

    // MARK: - Private helpers

    private func convertToOutput(
        inputBuffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        outputFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        // Estimate output capacity based on sample-rate ratio; allow some slack.
        let ratio = outputFormat.sampleRate / inputBuffer.format.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio + 1_024)

        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: outputCapacity
        ) else { return nil }

        var error: NSError?
        // Simple non-blocking conversion: always return the current buffer once,
        // then signal end-of-stream. Use a class to sidestep the Swift 6
        // capture-of-var restriction inside the non-Sendable callback block.
        let providedBox = ProvidedBox()
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if providedBox.flag {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedBox.flag = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        converter.convert(to: outputBuffer, error: &error, withInputFrom: inputBlock)
        if error != nil { return nil }
        return outputBuffer
    }

    private static func makeChunkPayload(
        from samples: [Float],
        meetingId: String,
        sequenceNumber: Int,
        sampleRateOut: Double,
        channelsOut: AVAudioChannelCount
    ) -> AudioChunkPayload {
        // Serialize Float32 little-endian and base64-encode. Backend expects the
        // same format desktop emits: `data: base64(Float32Array)`.
        let data = samples.withUnsafeBufferPointer { buf -> Data in
            Data(buffer: buf)
        }
        return AudioChunkPayload(
            meetingId: meetingId,
            sequenceNumber: sequenceNumber,
            source: .microphone,
            timestamp: Int(Date().timeIntervalSince1970 * 1000),
            duration: Double(samples.count) / sampleRateOut,
            sampleRate: Int(sampleRateOut),
            channels: Int(channelsOut),
            samples: samples.count,
            data: data.base64EncodedString()
        )
    }
}
