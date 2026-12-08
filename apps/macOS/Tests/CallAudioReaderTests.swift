import AVFAudio
import Foundation
import Testing
@testable import EarshotMac

@Suite struct CallAudioReaderTests {
    /// Writes a 16-bit PCM WAV with the same sine in every channel.
    private static func writeWAV(_ url: URL, rate: Double, channels: Int, seconds: Double) throws {
        let frames = AVAudioFrameCount((seconds * rate).rounded())
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let data = buffer.floatChannelData else {
            throw CocoaError(.fileWriteUnknown)
        }
        buffer.frameLength = frames
        let sine = SyntheticSignal.sine(freq: 1000, amp: 0.5, seconds: seconds, rate: rate)
        for channel in 0..<channels {
            for frame in 0..<Int(frames) { data[channel][frame] = sine[frame] }
        }
        try file.write(from: buffer)
    }

    /// Every sample the stream gives, in order.
    private static func drain(_ url: URL) throws -> [Float] {
        let stream = try MacCallAudioStream(url: url)
        var out: [Float] = []
        while let chunk = try stream.next() {
            #expect(!chunk.isEmpty)
            out.append(contentsOf: chunk)
        }
        return out
    }

    @Test func stereo48kWAVReadsAs16kMono() throws {
        let dir = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("far_remote.wav")
        try Self.writeWAV(url, rate: 48_000, channels: 2, seconds: 2)
        let samples = try Self.drain(url)
        #expect(abs(samples.count - 32_000) <= 1_600)
        // Both channels carry the same tone, so averaging keeps its level.
        let middle = Array(samples[8_000..<24_000])
        let meanSquare = middle.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(middle.count)
        #expect(abs(10 * log10(meanSquare) - -9.03) < 0.5)
    }

    @Test func mono16kFLACReadsUnchanged() throws {
        let dir = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("near_me.flac")
        // Values that are whole steps of a 16-bit sample.
        let known = (0..<16_000).map { Float(($0 * 37) % 2_000 - 1_000) / 32768 }
        try ChannelFileWriterTests.write(known, rate: 16_000, to: url)
        let samples = try Self.drain(url)
        #expect(abs(samples.count - known.count) <= 16)
        for i in 0..<min(samples.count, known.count) {
            #expect(abs(samples[i] - known[i]) <= 1.0 / 32768 + 1e-7)
        }
    }

    @Test func garbageFileThrows() throws {
        let dir = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("near_me.wav")
        try Data(repeating: 0x5A, count: 4_096).write(to: url)
        #expect(throws: (any Error).self) { _ = try MacCallAudioStream(url: url) }
        #expect(throws: (any Error).self) { _ = try MacCallAudioStream(url: dir.appendingPathComponent("none.wav")) }
    }

    @Test func mixForTestingWritesAWAV() throws {
        let dir = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let microphone = dir.appendingPathComponent("near_me.flac")
        let callAudio = dir.appendingPathComponent("far_remote.wav")
        try ChannelFileWriterTests.write(SyntheticSignal.sine(freq: 440, amp: 0.2, seconds: 1, rate: 16_000),
                                         rate: 16_000, to: microphone)
        try Self.writeWAV(callAudio, rate: 48_000, channels: 2, seconds: 2)
        let destination = dir.appendingPathComponent("near.wav")
        let count = try MacCallAudioReader.mixForTesting(microphone: microphone, callAudio: callAudio, to: destination)
        #expect(abs(count - 32_000) <= 1_600)
        let mix = try AVAudioFile(forReading: destination)
        #expect(mix.fileFormat.sampleRate == 16_000)
        #expect(mix.fileFormat.channelCount == 1)
        #expect(abs(Int(mix.length) - 32_000) <= 1_600)
    }
}
