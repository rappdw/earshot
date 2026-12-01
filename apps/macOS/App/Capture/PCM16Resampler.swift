import AVFAudio
import Foundation

struct PCM16ResamplerError: Error, CustomStringConvertible {
    var description: String { "the audio converter could not be made" }
}

/// Hands one buffer to a converter's input block, once. The block is
/// @Sendable, so the "already given" state cannot be a captured variable.
private final class OneShotInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer?) { self.buffer = buffer }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// Mono Float32 at the device's rate to 16 kHz mono Int16, with the converter's
/// state kept between calls. Used only on the capture's writer queue.
final class PCM16Resampler {
    private static let outputRate: Double = 16_000

    private let converter: AVAudioConverter
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let inputRate: Double
    private var drained = false

    init(inputRate: Double) throws {
        guard inputRate > 0,
              let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputRate,
                                        channels: 1, interleaved: false),
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.outputRate,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else {
            throw PCM16ResamplerError()
        }
        self.converter = converter
        self.inputFormat = input
        self.outputFormat = output
        self.inputRate = inputRate
    }

    private func capacity(for frames: Int) -> AVAudioFrameCount {
        AVAudioFrameCount((Double(frames) * Self.outputRate / inputRate).rounded(.up)) + 64
    }

    /// One buffer in, whatever the converter has ready out. After flush() it returns [].
    func convert(_ samples: [Float]) -> [Int16] {
        guard !drained, !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = input.floatChannelData?[0],
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity(for: samples.count))
        else { return [] }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        input.frameLength = AVAudioFrameCount(samples.count)

        let shot = OneShotInput(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard let next = shot.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return next
        }
        guard status != .error, error == nil else { return [] }
        return Self.samples(of: output)
    }

    /// Ends the stream and returns the tail the converter was holding. A second
    /// call returns [].
    func flush() -> [Int16] {
        guard !drained else { return [] }
        drained = true
        var out: [Int16] = []
        // The tail is short; the loop ends when a call returns no frames.
        for _ in 0..<16 {
            guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity(for: 4_096)) else { break }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                inputStatus.pointee = .endOfStream
                return nil
            }
            guard status != .error, error == nil else { break }
            let piece = Self.samples(of: output)
            if piece.isEmpty { break }
            out.append(contentsOf: piece)
        }
        return out
    }

    private static func samples(of buffer: AVAudioPCMBuffer) -> [Int16] {
        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: count))
    }
}
