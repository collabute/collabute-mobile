import AVFoundation

extension AVAudioConverter {
    /// Converts one input buffer into `output`, resampling if the formats
    /// differ (unlike `convert(to:from:)`). The input block hands `input` over
    /// once and then reports `.noDataNow`, so the converter keeps its state for
    /// the next buffer.
    public func convert(_ input: AVAudioPCMBuffer, into output: AVAudioPCMBuffer) throws {
        let source = SingleBufferSource(input)
        var error: NSError?
        convert(to: output, error: &error) { _, status in source.next(status) }
        if let error { throw error }
    }
}

/// Older SDKs import the input block as `@Sendable`, which rules out capturing
/// a mutable flag or the buffer directly. The converter calls the block
/// synchronously inside `convert`, so this is never shared across threads.
private final class SingleBufferSource: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = .noDataNow
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
