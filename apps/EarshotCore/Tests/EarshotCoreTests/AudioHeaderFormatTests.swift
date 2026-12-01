import Foundation
import Testing
import EarshotCore

struct AudioHeaderFormatTests {
    private func write(_ data: Data, _ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @Test func flacRateAndChannels() throws {
        try LibraryFixtures.withDirectory { dir in
            let mono = try write(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 1), "a.flac", in: dir)
            let stereo = try write(MacTranscriberHarness.flacHeader(rate: 48_000, channels: 2), "b.flac", in: dir)
            #expect(AudioHeader.format(of: mono) == AudioFormatSummary(container: .flac, sampleRate: 16_000, channels: 1))
            #expect(AudioHeader.format(of: stereo) == AudioFormatSummary(container: .flac, sampleRate: 48_000, channels: 2))
            // A rate whose low four bits are not zero, and the highest channel count.
            let odd = try write(MacTranscriberHarness.flacHeader(rate: 44_100, channels: 8), "c.flac", in: dir)
            #expect(AudioHeader.format(of: odd) == AudioFormatSummary(container: .flac, sampleRate: 44_100, channels: 8))
        }
    }

    @Test func wavRateAndChannels() throws {
        try LibraryFixtures.withDirectory { dir in
            let url = try write(MacTranscriberHarness.wavHeader(rate: 44_100, channels: 2), "a.wav", in: dir)
            #expect(AudioHeader.format(of: url) == AudioFormatSummary(container: .wav, sampleRate: 44_100, channels: 2))
        }
    }

    @Test func wavFmtAfterAnotherChunk() throws {
        try LibraryFixtures.withDirectory { dir in
            let header = MacTranscriberHarness.wavHeader(rate: 32_000, channels: 2)
            // RIFF/WAVE, an odd-sized LIST chunk (padded), then the fmt chunk and the data chunk.
            var bytes = Array(header[0..<12])
            bytes += Array("LIST".utf8) + [7, 0, 0, 0] + [UInt8](repeating: 9, count: 7) + [0]
            bytes += Array(header[12...])
            let url = try write(Data(bytes), "a.wav", in: dir)
            #expect(AudioHeader.format(of: url) == AudioFormatSummary(container: .wav, sampleRate: 32_000, channels: 2))
        }
    }

    @Test func wavChannelCountUsesBothBytes() throws {
        try LibraryFixtures.withDirectory { dir in
            let url = try write(MacTranscriberHarness.wavHeader(rate: 8_000, channels: 258), "a.wav", in: dir)
            #expect(AudioHeader.format(of: url) == AudioFormatSummary(container: .wav, sampleRate: 8_000, channels: 258))
        }
    }

    @Test func unknownIsNil() throws {
        try LibraryFixtures.withDirectory { dir in
            let text = try write(Data("not audio at all, just text that is long enough".utf8), "a.flac", in: dir)
            let short = try write(Data("fLaC".utf8), "b.flac", in: dir)
            let dataFirst = try write(LibraryFixtures.wavDataBeforeFmt(), "c.wav", in: dir)
            #expect(AudioHeader.format(of: text) == nil)
            #expect(AudioHeader.format(of: short) == nil)
            #expect(AudioHeader.format(of: dataFirst) == nil)
            #expect(AudioHeader.format(of: dir.appendingPathComponent("missing.wav")) == nil)
        }
    }

    @Test func zeroChannelsIsNil() throws {
        try LibraryFixtures.withDirectory { dir in
            let wav = try write(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 0), "a.wav", in: dir)
            let zeroRate = try write(MacTranscriberHarness.wavHeader(rate: 0, channels: 1), "b.wav", in: dir)
            let flacZeroRate = try write(MacTranscriberHarness.flacHeader(rate: 0, channels: 1), "c.flac", in: dir)
            #expect(AudioHeader.format(of: wav) == nil)
            #expect(AudioHeader.format(of: zeroRate) == nil)
            #expect(AudioHeader.format(of: flacZeroRate) == nil)
        }
    }
}
