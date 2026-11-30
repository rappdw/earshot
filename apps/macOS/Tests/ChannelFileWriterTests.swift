import Foundation
import Testing
@testable import EarshotMac

@Suite struct ChannelFileWriterTests {
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes `samples` at `rate` in 480-frame chunks and finishes the file.
    static func write(_ samples: [Float], rate: Double, to url: URL) throws {
        let writer = try ChannelFileWriter(url: url, inputSampleRate: rate)
        var index = 0
        while index < samples.count {
            let end = min(index + 480, samples.count)
            try writer.append(Array(samples[index..<end]))
            index = end
        }
        try writer.finish()
    }

    @Test func writesFLAC16kMono() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tone.flac")
        try Self.write(SyntheticSignal.sine(freq: 1000, amp: 0.5, seconds: 1, rate: 48_000), rate: 48_000, to: url)

        let contents = try AudioFileReader.read(url)
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
        #expect(contents.formatName == "flac")
        #expect(abs(contents.samples.count - 16_000) <= 64)
    }

    @Test func resamplesWithoutDistortion() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tone.flac")
        try Self.write(SyntheticSignal.sine(freq: 1000, amp: 0.5, seconds: 1, rate: 48_000), rate: 48_000, to: url)

        let samples = try AudioFileReader.read(url).samples
        let middle = Array(samples[4_000..<12_000])
        let meanSquare = middle.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(middle.count)
        let rmsDB = 10 * log10(meanSquare)
        #expect(abs(rmsDB - -9.03) < 0.5)

        var crossings = 0
        for i in 1..<middle.count where (middle[i - 1] < 0) != (middle[i] < 0) { crossings += 1 }
        #expect(abs(crossings - 1000) <= 10)
    }

    @Test func finishTwiceIsSafe() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = try ChannelFileWriter(url: folder.appendingPathComponent("a.flac"), inputSampleRate: 16_000)
        try writer.append([0.1, 0.2])
        try writer.finish()
        try writer.finish()
    }
}
