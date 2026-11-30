import Foundation
import Testing
import EarshotCore

struct AudioHeaderTests {
    private func duration(_ data: Data?) throws -> Double? {
        try LibraryFixtures.withDirectory { dir in
            let url = dir.appendingPathComponent("a.bin")
            if let data { try data.write(to: url) }
            return AudioHeader.durationSeconds(of: url)
        }
    }

    @Test func flacStreamInfo() throws {
        #expect(try duration(LibraryFixtures.flacHeader(sampleRate: 44100, totalSamples: 441_000)) == 10.0)
        let big: UInt64 = 5_000_000_000   // above 2^32
        let d = try #require(try duration(LibraryFixtures.flacHeader(sampleRate: 48000, totalSamples: big)))
        #expect(d == Double(big) / 48000)
    }

    @Test func flacUnknownTotalIsNil() throws {
        #expect(try duration(LibraryFixtures.flacHeader(sampleRate: 44100, totalSamples: 0)) == nil)
        #expect(try duration(LibraryFixtures.flacHeader(sampleRate: 0, totalSamples: 100)) == nil)
    }

    @Test func flacWrongFirstBlockIsNil() throws {
        var h = LibraryFixtures.flacHeader(sampleRate: 44100, totalSamples: 441_000)
        h[4] = 0x84   // type 4, not STREAMINFO
        #expect(try duration(h) == nil)
        var wrongLength = LibraryFixtures.flacHeader(sampleRate: 44100, totalSamples: 441_000)
        wrongLength[7] = 35
        #expect(try duration(wrongLength) == nil)
        #expect(try duration(Data(LibraryFixtures.flacHeader(sampleRate: 44100, totalSamples: 441_000).prefix(30))) == nil)
    }

    @Test func wavFromDataChunk() throws {
        #expect(try duration(LibraryFixtures.wav(byteRate: 32000, dataBytes: 64000)) == 2.0)
    }

    @Test func wavSkipsChunkBeforeData() throws {
        let data = LibraryFixtures.wav(byteRate: 32000, dataBytes: 64000, extraChunkBefore: ("LIST", 9))
        #expect(try duration(data) == 2.0)
    }

    @Test func wavUnfinalizedUsesFileSize() throws {
        for declared: UInt32 in [0, 0xFFFF_FFFF, 1_000_000] {
            let data = LibraryFixtures.wav(byteRate: 32000, dataBytes: 64000, declaredDataSize: declared)
            #expect(try duration(data) == 2.0)
        }
    }

    @Test func wavDataBeforeFmtIsNil() throws {
        #expect(try duration(LibraryFixtures.wavDataBeforeFmt()) == nil)
    }

    @Test func wavChunkPastEndBeforeDataIsNil() throws {
        var data = LibraryFixtures.wav(byteRate: 32000, dataBytes: 0, extraChunkBefore: ("LIST", 9))
        data = Data(data.prefix(50))   // cut inside the LIST body
        #expect(try duration(data) == nil)
    }

    @Test func unknownFormatsAreNil() throws {
        var rf64 = LibraryFixtures.wav(byteRate: 32000, dataBytes: 64000)
        rf64.replaceSubrange(0..<4, with: Array("RF64".utf8))
        #expect(try duration(rf64) == nil)
        #expect(try duration(Data("OggS".utf8) + Data(count: 60)) == nil)
        #expect(try duration(Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])) == nil)
        #expect(try duration(Data()) == nil)
        #expect(try duration(nil) == nil)
    }

    @Test func largeFileAnswersFromHeader() throws {
        try LibraryFixtures.withDirectory { dir in
            let size = 200_000_000
            let url = dir.appendingPathComponent("big.wav")
            try LibraryFixtures.wav(byteRate: 32000, dataBytes: 0, declaredDataSize: UInt32(size)).write(to: url)
            let handle = try FileHandle(forWritingTo: url)
            let header = try handle.seekToEnd()
            try handle.truncate(atOffset: header + UInt64(size))
            try handle.close()
            #expect(AudioHeader.durationSeconds(of: url) == Double(size) / 32000)
        }
    }

    @Test func readsOnlyTheHeader() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/EarshotCore/AudioHeader.swift"), encoding: .utf8)
        #expect(!source.contains("readToEnd"))
        #expect(!source.contains("Data(contentsOf"))
        #expect(!source.contains("readData(ofLength"))
    }
}
