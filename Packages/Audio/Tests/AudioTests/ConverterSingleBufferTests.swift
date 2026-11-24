import AVFoundation
import Testing
import Audio

struct ConverterSingleBufferTests {
    private let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    private func tone(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: input, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) {
            samples[i] = 0.5 * sin(2 * .pi * 440 * Float(i) / 48_000)
        }
        return buffer
    }

    @Test func resamplesTheBufferOnceEvenWithRoomForMore() throws {
        let converter = try #require(AVAudioConverter(from: input, to: output))
        let out = try #require(AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 16_000))

        try converter.convert(try tone(frames: 4_800), into: out)

        #expect(out.frameLength > 0)
        #expect(out.frameLength <= 1_600)
    }

    @Test func keepsConverterStateAcrossBuffers() throws {
        let converter = try #require(AVAudioConverter(from: input, to: output))
        var total: AVAudioFrameCount = 0
        for _ in 0..<3 {
            let out = try #require(AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 16_000))
            try converter.convert(try tone(frames: 4_800), into: out)
            #expect(out.frameLength <= 1_600)
            total += out.frameLength
        }
        #expect(total > 3_200)
        #expect(total <= 4_800)
    }
}
