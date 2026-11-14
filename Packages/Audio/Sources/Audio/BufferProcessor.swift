import Accelerate
import Foundation
@preconcurrency import AVFoundation
import OSLog

private let bufferLog = Logger(subsystem: "com.collabute.mobile", category: "Buffer")

/// Turns tap buffers into 500 ms `AudioChunkPayload`s.
///
/// The tap side (`makeTapHandler`) only converts into a reused buffer, takes
/// the RMS with vDSP, copies the samples into a fixed-capacity
/// `ChunkAssembler` under an unfair lock, and pokes a dispatch source. Chunk
/// slicing, Float32 serialisation, base64 and stream yields happen on the
/// worker queue, never on the tap thread.
final class BufferProcessor: @unchecked Sendable {
    private struct Shared: Sendable {
        var assembler: ChunkAssembler
        var rms: Float = 0
        var converterFailures = 0
    }

    private let shared: OSAllocatedUnfairLock<Shared>
    private let emitQueue = DispatchQueue(label: "com.collabute.mobile.audio-buffer-emit", qos: .userInitiated)
    private let signal: DispatchSourceUserDataAdd

    private let sampleRateOut: Double
    private let channelsOut: AVAudioChannelCount

    // Confined to emitQueue.
    private var meetingId = ""
    private var continuation: AsyncStream<AudioChunkPayload>.Continuation?
    private var levelContinuation: AsyncStream<Double>.Continuation?
    private var firstBufferPending = false
    private var reportedOverwritten = 0
    private var reportedFailures = 0

    init(sampleRate: Double, channels: AVAudioChannelCount, samplesPerChunk: Int) {
        self.sampleRateOut = sampleRate
        self.channelsOut = channels
        self.shared = OSAllocatedUnfairLock(initialState: Shared(assembler: ChunkAssembler(samplesPerChunk: samplesPerChunk)))
        self.signal = DispatchSource.makeUserDataAddSource(queue: emitQueue)
        signal.setEventHandler { [weak self] in self?.drain(flushPartial: false) }
        signal.activate()
    }

    deinit {
        signal.cancel()
    }

    // MARK: - Streams

    func makeStream() -> AsyncStream<AudioChunkPayload> {
        let (stream, cont) = AsyncStream.makeStream(of: AudioChunkPayload.self, bufferingPolicy: .unbounded)
        emitQueue.sync {
            continuation?.finish()
            continuation = cont
        }
        return stream
    }

    /// Normalized 0…1 level, one per tap buffer (about 12 a second).
    func makeLevelStream() -> AsyncStream<Double> {
        let (stream, cont) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        emitQueue.sync {
            levelContinuation?.finish()
            levelContinuation = cont
        }
        return stream
    }

    // MARK: - Lifecycle

    func reset(meetingId: String) {
        shared.withLock { state in
            state.assembler.reset()
            state.rms = 0
            state.converterFailures = 0
        }
        emitQueue.sync {
            self.meetingId = meetingId
            firstBufferPending = true
            reportedOverwritten = 0
            reportedFailures = 0
        }
    }

    /// Emits what's left (a final partial chunk included) and ends both
    /// streams, in order after every chunk already queued. Call once the tap
    /// is removed.
    func finish() {
        emitQueue.sync {
            drain(flushPartial: true)
            continuation?.finish()
            continuation = nil
            levelContinuation?.finish()
            levelContinuation = nil
        }
    }

    // MARK: - Tap

    /// A tap block converting `input` to `output`. Each install gets its own
    /// converter, so a route change never swaps one under a running tap.
    func makeTapHandler(input: AVAudioFormat, output: AVAudioFormat) -> AVAudioNodeTapBlock? {
        guard let converter = TapConverter(from: input, to: output) else { return nil }
        let shared = self.shared
        let signal = self.signal
        return { buffer, _ in
            guard let out = converter.convert(buffer), let channel = out.floatChannelData, out.frameLength > 0 else {
                shared.withLock { $0.converterFailures += 1 }
                signal.add(data: 1)
                return
            }
            let frames = Int(out.frameLength)
            var rms: Float = 0
            vDSP_rmsqv(channel[0], 1, &rms, vDSP_Length(frames))
            let samples = UnsafeBufferPointer(start: channel[0], count: frames)
            shared.withLockUnchecked { state in
                state.assembler.append(samples)
                state.rms = rms
            }
            signal.add(data: 1)
        }
    }

    // MARK: - Worker

    private func drain(flushPartial: Bool) {
        let (chunks, rms, overwritten, failures) = shared.withLock { state in
            (state.assembler.takeChunks(flushPartial: flushPartial), state.rms, state.assembler.overwrittenSamples, state.converterFailures)
        }
        if firstBufferPending, !chunks.isEmpty || rms > 0 {
            firstBufferPending = false
            bufferLog.info("first audio buffered")
        }
        if overwritten > reportedOverwritten {
            bufferLog.error("chunk worker fell behind; \(overwritten - self.reportedOverwritten) samples overwritten")
            reportedOverwritten = overwritten
        }
        if failures > reportedFailures {
            bufferLog.error("audio conversion failed for \(failures - self.reportedFailures) buffers")
            reportedFailures = failures
        }
        for chunk in chunks {
            continuation?.yield(Self.makeChunkPayload(
                from: chunk.samples,
                meetingId: meetingId,
                sequenceNumber: chunk.sequence,
                sampleRateOut: sampleRateOut,
                channelsOut: channelsOut
            ))
        }
        levelContinuation?.yield(normalizedLevel(rms: rms))
    }

    static func makeChunkPayload(
        from samples: [Float],
        meetingId: String,
        sequenceNumber: Int,
        sampleRateOut: Double,
        channelsOut: AVAudioChannelCount
    ) -> AudioChunkPayload {
        // Float32 little-endian, base64: the format desktop emits.
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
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

/// Converter plus a reused output buffer and input block, so a tap callback
/// allocates nothing in steady state. Used only from the tap thread.
private final class TapConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private var output: AVAudioPCMBuffer
    private var pending: AVAudioPCMBuffer?
    private lazy var inputBlock: AVAudioConverterInputBlock = { [unowned self] _, status in
        guard let buffer = self.pending else {
            status.pointee = .noDataNow
            return nil
        }
        self.pending = nil
        status.pointee = .haveData
        return buffer
    }

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        guard input.sampleRate > 0, input.channelCount > 0,
              let converter = AVAudioConverter(from: input, to: output),
              let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: Self.capacity(for: 4_096, from: input, to: output))
        else { return nil }
        self.converter = converter
        self.format = output
        self.output = buffer
    }

    private static func capacity(for frames: AVAudioFrameCount, from input: AVAudioFormat, to output: AVAudioFormat) -> AVAudioFrameCount {
        AVAudioFrameCount((Double(frames) * output.sampleRate / input.sampleRate).rounded(.up)) + 1_024
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let needed = Self.capacity(for: buffer.frameLength, from: buffer.format, to: format)
        if output.frameCapacity < needed {
            guard let bigger = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: needed) else { return nil }
            output = bigger
        }
        output.frameLength = 0
        pending = buffer
        var error: NSError?
        let status = converter.convert(to: output, error: &error, withInputFrom: inputBlock)
        pending = nil
        guard status != .error, error == nil else { return nil }
        return output
    }
}
