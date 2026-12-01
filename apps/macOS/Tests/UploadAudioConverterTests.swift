import AVFAudio
import Foundation
import Testing
@testable import EarshotMac

@Suite struct UploadAudioConverterTests {
    private static func folder() throws -> URL {
        try ChannelFileWriterTests.temporaryFolder()
    }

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

    @Test func stereo48kWAVBecomes16kMonoFLAC() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("far_remote.wav")
        let destination = dir.appendingPathComponent("far.flac")
        try Self.writeWAV(source, rate: 48_000, channels: 2, seconds: 2)

        let result = try UploadAudioConverter().convert(source: source, destination: destination)
        #expect(result.sourceRate == 48_000)
        #expect(result.sourceFrames == 96_000)
        #expect(abs(result.outputFrames - 32_000) <= 1_600)

        let contents = try AudioFileReader.read(destination)
        #expect(contents.formatName == "flac")
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
        #expect(abs(contents.samples.count - 32_000) <= 1_600)
        // The two channels were the same tone, so the mix keeps its level.
        let middle = Array(contents.samples[8_000..<24_000])
        let meanSquare = middle.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(middle.count)
        #expect(abs(10 * log10(meanSquare) - -9.03) < 0.5)
    }

    @Test func mono16kWAVConverts() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("near_me.wav")
        let destination = dir.appendingPathComponent("near.flac")
        try Self.writeWAV(source, rate: 16_000, channels: 1, seconds: 1)

        let result = try UploadAudioConverter().convert(source: source, destination: destination)
        #expect(result.sourceFrames == 16_000)
        #expect(abs(result.outputFrames - 16_000) <= 1_600)
        let contents = try AudioFileReader.read(destination)
        #expect(contents.formatName == "flac")
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
    }

    @Test func sourceFileIsUnchanged() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("far_remote.wav")
        try Self.writeWAV(source, rate: 48_000, channels: 2, seconds: 1)
        let bytes = try Data(contentsOf: source)
        let before = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date

        _ = try UploadAudioConverter().convert(source: source, destination: dir.appendingPathComponent("far.flac"))
        #expect(try Data(contentsOf: source) == bytes)
        let after = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
        #expect(after == before)
    }

    @Test func garbageSourceIsUnreadable() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("far_remote.wav")
        let destination = dir.appendingPathComponent("far.flac")
        try Data(repeating: 0x5A, count: 4_096).write(to: source)
        #expect(throws: UploadAudioConverter.Failure.unreadableSource) {
            try UploadAudioConverter().convert(source: source, destination: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func missingSourceIsUnreadable() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: UploadAudioConverter.Failure.unreadableSource) {
            try UploadAudioConverter().convert(source: dir.appendingPathComponent("none.wav"),
                                               destination: dir.appendingPathComponent("far.flac"))
        }
    }
}
