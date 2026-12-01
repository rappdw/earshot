import Foundation
import Testing
import EarshotCore

struct AudioRetentionTests {
    private typealias R = RetentionFixtures
    private let now = R.now

    private func urls(_ files: [LibraryAudioFile]) -> [String] { files.map { $0.url.lastPathComponent } }

    @Test func returnsOldTranscribedAudio() {
        let e = R.entry(name: "a", startedAt: now - 15 * R.day)
        let due = AudioRetention.expiredAudio(in: [e], now: now, days: 14)
        #expect(urls(due) == ["far_remote.flac", "near_me.flac", "monitor_stereo.wav"])
    }

    @Test func boundaryIsInclusive() {
        let exact = R.entry(name: "a", startedAt: now - 14 * R.day)
        let almost = R.entry(name: "b", startedAt: now - 14 * R.day + 1)
        #expect(AudioRetention.expiredAudio(in: [exact], now: now, days: 14).count == 3)
        #expect(AudioRetention.expiredAudio(in: [almost], now: now, days: 14).isEmpty)
    }

    @Test func untranscribedNeverReturned() {
        let plain = R.entry(name: "a", startedAt: now - 1000 * R.day, hasTranscript: false)
        let ignored = R.entry(name: "b", startedAt: now - 1000 * R.day, hasTranscript: false, isIgnored: true)
        #expect(AudioRetention.expiredAudio(in: [plain, ignored], now: now, days: 1).isEmpty)
    }

    @Test func zeroDaysNeverDeletes() {
        let e = R.entry(name: "a", startedAt: now - 100 * R.day)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: 1).count == 3)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: 0).isEmpty)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: -3).isEmpty)
    }

    @Test func keepsAudioWithJobState() {
        let e = R.entry(name: "a", startedAt: now - 100 * R.day, hasJob: true)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: 14).isEmpty)
    }

    @Test func fallsBackToAudioDate() {
        let old = R.audioFile("a", "far_remote.flac", modifiedAt: now - 20 * R.day)
        let recent = R.audioFile("a", "near_me.flac", modifiedAt: now - 2 * R.day)
        let onlyOld = R.entry(name: "a", startedAt: nil, audio: [old])
        let mixed = R.entry(name: "b", startedAt: nil, audio: [old, recent])
        #expect(AudioRetention.referenceDate(of: mixed) == now - 2 * R.day)
        #expect(AudioRetention.expiredAudio(in: [onlyOld], now: now, days: 14).count == 1)
        #expect(AudioRetention.expiredAudio(in: [mixed], now: now, days: 14).isEmpty)
    }

    @Test func noDateKeepsAudio() {
        let e = R.entry(name: "a", startedAt: nil,
                        audio: [R.audioFile("a", "far_remote.flac", modifiedAt: nil)])
        #expect(AudioRetention.referenceDate(of: e) == nil)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: 1).isEmpty)
    }

    @Test func futureStartKept() {
        let e = R.entry(name: "a", startedAt: now + 30 * R.day)
        #expect(AudioRetention.expiredAudio(in: [e], now: now, days: 1).isEmpty)
    }

    @Test func orderFollowsEntries() {
        let a = R.entry(name: "a", startedAt: now - 30 * R.day, audio: [R.audioFile("a", "near_me.wav")])
        let b = R.entry(name: "b", startedAt: now - 30 * R.day, audio: [R.audioFile("b", "far_remote.flac")])
        let due = AudioRetention.expiredAudio(in: [a, b], now: now, days: 14)
        #expect(due.map { $0.url.path } == ["/nonexistent/a/near_me.wav", "/nonexistent/b/far_remote.flac"])
    }

    @Test func scannedLibrary() throws {
        try LibraryFixtures.withDirectory { dir in
            typealias F = LibraryFixtures
            let transcript = Data("{}".utf8)
            let files: [String: Data] = ["far_remote.flac": F.audio(bytes: 2048),
                                         "monitor_stereo.wav": F.audio(bytes: 2048),
                                         "transcript.json": transcript]
            let old = try F.meeting("2026-11-08_100000_old", in: dir, files: files)
            try F.meeting("2026-11-08_110000_untranscribed", in: dir,
                          files: ["far_remote.flac": F.audio(bytes: 2048)])
            try F.meeting("2026-11-26_100000_recent", in: dir, files: files)
            let scanned = try library(dir).scan().entries
            let due = AudioRetention.expiredAudio(in: scanned, now: F.now, days: 14)
            let expected = ["far_remote.flac", "monitor_stereo.wav"].map {
                old.appendingPathComponent($0).standardizedFileURL.path
            }
            #expect(Set(due.map { $0.url.standardizedFileURL.path }) == Set(expected))
            #expect(due.count == 2)
            for file in due { #expect(FileManager.default.fileExists(atPath: file.url.path)) }
        }
    }
}
