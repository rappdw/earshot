import Foundation
import Testing
import EarshotCore

struct CallMixTests {
    private static let micName = "near_me.dat"
    private static let callName = "far_remote.dat"

    private func units(_ values: [Int]) -> [Float] { values.map { Float($0) / 32768 } }

    /// Writes the mix of two sample lists into a new folder; the folder is the caller's to remove.
    private func mix(_ a: [Float], _ b: [Float], chunk: Int = 4096,
                     fake: FakeCallAudio? = nil) throws -> (report: CallMixReport, wav: WAVBytes, bytes: Data, dir: URL) {
        let dir = try RepoFiles.temporaryDirectory()
        let reader = fake ?? FakeCallAudio(.samples([Self.micName: a, Self.callName: b]), chunkSize: chunk)
        let destination = dir.appendingPathComponent("near.wav")
        let report = try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                                       callAudio: dir.appendingPathComponent(Self.callName),
                                       reader: reader, to: destination)
        let bytes = try Data(contentsOf: destination)
        return (report, try #require(WAVBytes(bytes)), bytes, dir)
    }

    @Test func sumIsSampleBySample() throws {
        let m = try mix(units([100, -200, 300, 0]), units([5, 6, -7, 8]))
        defer { try? FileManager.default.removeItem(at: m.dir) }
        #expect(m.wav.samples == [105, -194, 293, 8])
        #expect(m.report.scale == 1)
        #expect(m.report.microphoneSamples == 4 && m.report.callAudioSamples == 4 && m.report.mixSamples == 4)
    }

    @Test func shorterIsPaddedWithSilence() throws {
        let longer = units([1, 2, 3, 4, 5, 6, 7, 8])
        let shorter = units([10, 20, 30])
        let first = try mix(shorter, longer)
        defer { try? FileManager.default.removeItem(at: first.dir) }
        #expect(first.wav.samples == [11, 22, 33, 4, 5, 6, 7, 8])
        #expect(first.report.mixSamples == 8)
        #expect(first.report.microphoneSamples == 3 && first.report.callAudioSamples == 8)
        let second = try mix(longer, shorter)
        defer { try? FileManager.default.removeItem(at: second.dir) }
        #expect(second.wav.samples == [11, 22, 33, 4, 5, 6, 7, 8])
        #expect(second.report.microphoneSamples == 8 && second.report.callAudioSamples == 3)
    }

    @Test func peakAboveLimitScalesTo098() throws {
        let a = units([30_000, -20_000, 1_000, 0])
        let b = units([30_000, -20_000, 500, 0])
        let m = try mix(a, b)
        defer { try? FileManager.default.removeItem(at: m.dir) }
        #expect(m.report.peak == 60_000.0 / 32768)
        #expect(m.report.scale == 0.98 / m.report.peak)
        let loudest = m.wav.samples.map { abs(Int($0)) }.max() ?? 0
        #expect(loudest == 32_112 || loudest == 32_113)
        #expect(m.wav.samples[1] < 0)
        // Every sample is scaled by the same factor.
        let expected = CallMix.pcm16((a[2] + b[2]) * m.report.scale)
        #expect(m.wav.samples[2] == expected)
    }

    @Test func peakAtOrBelowLimitIsUnchanged() throws {
        let exactly = try mix([0.49], [0.49])
        defer { try? FileManager.default.removeItem(at: exactly.dir) }
        #expect(exactly.report.peak == CallMix.peakLimit)
        #expect(exactly.report.scale == 1)
        #expect(exactly.wav.samples == [CallMix.pcm16(0.98)])
        let below = try mix(units([32_000, -100]), units([0, 0]))
        defer { try? FileManager.default.removeItem(at: below.dir) }
        #expect(below.report.scale == 1)
        #expect(below.wav.samples == [32_000, -100])
    }

    @Test func scaleForPeak() {
        #expect(CallMix.scale(forPeak: 0) == 1)
        #expect(CallMix.scale(forPeak: 0.5) == 1)
        #expect(CallMix.scale(forPeak: 0.98) == 1)
        #expect(CallMix.scale(forPeak: 1.96) == 0.5)
        #expect(CallMix.scale(forPeak: 2.0) == CallMix.peakLimit / 2.0)
        #expect(CallMix.scale(forPeak: .nan) == 1)
        #expect(CallMix.scale(forPeak: .infinity) == 1)
    }

    @Test func pcm16Rounding() {
        #expect(CallMix.pcm16(0) == 0)
        #expect(CallMix.pcm16(1.0 / 32768) == 1)
        #expect(CallMix.pcm16(0.5 / 32768) == 1)       // ties away from zero
        #expect(CallMix.pcm16(-0.5 / 32768) == -1)
        #expect(CallMix.pcm16(0.4 / 32768) == 0)
        #expect(CallMix.pcm16(1.5 / 32768) == 2)
        #expect(CallMix.pcm16(1.0) == 32_767)
        #expect(CallMix.pcm16(-1.0) == -32_768)
        #expect(CallMix.pcm16(-32_767.0 / 32768) == -32_767)
        #expect(CallMix.pcm16(32_767.0 / 32768) == 32_767)
        #expect(CallMix.pcm16(2.5) == 32_767)
        #expect(CallMix.pcm16(-2.5) == -32_768)
        #expect(CallMix.pcm16(.nan) == 0)
        #expect(CallMix.pcm16(.infinity) == 0)
        #expect(CallMix.pcm16(-.infinity) == 0)
    }

    @Test(arguments: [1, 7, 65_536])
    func chunkBoundariesDoNotMatter(chunk: Int) throws {
        var state: UInt64 = 7
        func next() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state >> 40) % 40_000 - 20_000
        }
        let a = units((0..<3_000).map { _ in next() })
        let b = units((0..<2_300).map { _ in next() })
        let reference = try mix(a, b, chunk: 4096)
        defer { try? FileManager.default.removeItem(at: reference.dir) }
        #expect(reference.report.scale < 1)
        let other = try mix(a, b, chunk: chunk)
        defer { try? FileManager.default.removeItem(at: other.dir) }
        #expect(other.bytes == reference.bytes)
    }

    @Test func readsOnly() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: out) }
        let mic = dir.appendingPathComponent("near_me.flac"), call = dir.appendingPathComponent("far_remote.flac")
        try Data(repeating: 1, count: 4096).write(to: mic)
        try Data(repeating: 2, count: 4096).write(to: call)
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        for url in [mic, call] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }
        func snapshot() throws -> [String: (Data, Date?)] {
            var out: [String: (Data, Date?)] = [:]
            for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
                let url = dir.appendingPathComponent(name)
                out[name] = (try Data(contentsOf: url),
                             try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
            }
            return out
        }
        let before = try snapshot()
        _ = try CallMix.write(microphone: mic, callAudio: call, reader: FakeCallAudio(),
                              to: out.appendingPathComponent("near.wav"))
        let after = try snapshot()
        #expect(Set(before.keys) == Set(after.keys))
        for (name, value) in before {
            #expect(after[name]?.0 == value.0)
            #expect(after[name]?.1 == value.1)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["near.wav"])
    }

    @Test func unreadableSourceRemovesPartialFile() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("near.wav")
        for name in [Self.micName, Self.callName] { try Data(repeating: 3, count: 400).write(to: dir.appendingPathComponent(name)) }
        // The second pass over the call audio fails after the file was created.
        let reader = FakeCallAudio(.fail(names: [Self.callName], onPass: 2))
        #expect(throws: CallMixError.unreadableSource) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName), reader: reader, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(reader.opened == [Self.micName, Self.callName, Self.micName, Self.callName])
    }

    @Test func firstPassFailureWritesNothing() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("near.wav")
        #expect(throws: CallMixError.unreadableSource) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName),
                              reader: FakeCallAudio(.fail(names: [Self.micName], onPass: nil)), to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func existingDestinationIsCouldNotWriteAndUntouched() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("near.wav")
        try Data("mine".utf8).write(to: destination)
        #expect(throws: CallMixError.couldNotWrite) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName),
                              reader: FakeCallAudio(.samples([Self.micName: [0.1], Self.callName: [0.1]])),
                              to: destination)
        }
        #expect(try Data(contentsOf: destination) == Data("mine".utf8))
    }

    @Test func missingFolderIsCouldNotWrite() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: CallMixError.couldNotWrite) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName),
                              reader: FakeCallAudio(.samples([Self.micName: [0.1], Self.callName: [0.1]])),
                              to: dir.appendingPathComponent("gone/near.wav"))
        }
    }

    @Test func bothEmptyIsUnreadable() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("near.wav")
        #expect(throws: CallMixError.unreadableSource) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName),
                              reader: FakeCallAudio(.samples([Self.micName: [], Self.callName: []])), to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func missingReaderIsReported() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: CallMixError.readerMissing) {
            try CallMix.write(microphone: dir.appendingPathComponent(Self.micName),
                              callAudio: dir.appendingPathComponent(Self.callName),
                              reader: NoCallAudioReader(), to: dir.appendingPathComponent("near.wav"))
        }
    }

    @Test func wavHeaderIs16kMono16bit() throws {
        let m = try mix(units([1, 2, 3]), units([4, 5, 6]))
        defer { try? FileManager.default.removeItem(at: m.dir) }
        let wav = m.dir.appendingPathComponent("near.wav")
        let format = try #require(AudioHeader.format(of: wav))
        #expect(format.container == .wav && format.sampleRate == 16_000 && format.channels == 1)
        #expect(m.wav.sampleRate == 16_000 && m.wav.channels == 1 && m.wav.bitsPerSample == 16)
        #expect(m.bytes.count == 44 + 6)
        #expect(m.bytes.prefix(4) == Data("RIFF".utf8))
    }
}
