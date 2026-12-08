import AVFAudio
import EarshotCore
import Foundation

/// Decodes any file AVAudioFile opens (the Mac's FLACs, the command-line
/// tool's 48 kHz WAVs) to 16 kHz mono Float for the call mix and the speaker
/// labels. Thin: EarshotCore decides what to do with the samples. Stateless.
final class MacCallAudioReader: CallAudioReading {
    func open(_ url: URL) throws -> any CallAudioStream {
        try MacCallAudioStream(url: url)
    }
}

/// One pass over one file. Foundation-typed so the app tests can drive it
/// without EarshotCore.
final class MacCallAudioStream: CallAudioStream {
    static let chunkFrames: AVAudioFrameCount = 65_536

    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private let channelCount: Int
    /// nil when the file is already at 16 kHz.
    private let resampler: PCM16Resampler?
    private var readAll = false
    private var flushed = false

    /// Throws CallAudioError.unreadable when the file cannot be opened, the
    /// rate is not above 0, there is no channel, or the converter cannot be made.
    init(url: URL) throws {
        let opened: AVAudioFile
        do {
            opened = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw CallAudioError.unreadable
        }
        let format = opened.processingFormat
        let rate = format.sampleRate
        guard rate > 0, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunkFrames) else {
            throw CallAudioError.unreadable
        }
        if rate == 16_000 {
            resampler = nil
        } else {
            do {
                resampler = try PCM16Resampler(inputRate: rate)
            } catch {
                throw CallAudioError.unreadable
            }
        }
        file = opened
        self.buffer = buffer
        channelCount = Int(format.channelCount)
    }

    /// Reads up to chunkFrames and averages the channels. At 16000 Hz returns
    /// those samples; otherwise passes them through the resampler (reading more
    /// when it has nothing ready yet), then returns its tail once, then nil.
    func next() throws -> [Float]? {
        while true {
            if readAll {
                if let resampler, !flushed {
                    flushed = true
                    let tail = resampler.flush()
                    if !tail.isEmpty { return tail.map { Float($0) / 32768 } }
                }
                return nil
            }
            guard file.framePosition < file.length else {
                readAll = true
                continue
            }
            do {
                try file.read(into: buffer, frameCount: Self.chunkFrames)
            } catch {
                throw CallAudioError.unreadable
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channels = buffer.floatChannelData else {
                readAll = true
                continue
            }
            var mono = [Float](repeating: 0, count: frames)
            for channel in 0..<channelCount {
                let samples = channels[channel]
                for frame in 0..<frames { mono[frame] += samples[frame] }
            }
            if channelCount > 1 {
                let scale = 1 / Float(channelCount)
                for frame in 0..<frames { mono[frame] *= scale }
            }
            guard let resampler else { return mono }
            let converted = resampler.convert(mono)
            if converted.isEmpty { continue }
            return converted.map { Float($0) / 32768 }
        }
    }
}
