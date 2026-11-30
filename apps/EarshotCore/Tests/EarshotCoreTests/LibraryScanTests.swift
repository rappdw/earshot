import Foundation
import Testing
import EarshotCore

struct LibraryScanTests {
    private typealias F = LibraryFixtures
    private let flac2k = F.audio(bytes: 2048)

    private func iso(_ s: String) -> Date { MeetingTime.parse(s)! }

    private func rec(_ started: String?, title: String? = nil, ended: String? = "2026-11-28T10:00:00Z",
                     duration: Double? = 60) -> Data {
        F.record(title: title, startedAt: started, endedAt: ended, durationSec: duration)
    }

    @Test func findsMeetingsInRootBusinessAndPersonal() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z"))
            try F.meeting("2026-11-02_100000_b", in: dir.appendingPathComponent("business"), record: rec("2026-11-02T10:00:00Z"))
            try F.meeting("2026-11-03_100000_c", in: dir.appendingPathComponent("personal"), record: rec("2026-11-03T10:00:00Z"))
            let scan = try library(dir).scan()
            #expect(scan.problems.isEmpty)
            #expect(scan.entries.map(\.folder.name) == ["2026-11-03_100000_c", "2026-11-02_100000_b", "2026-11-01_100000_a"])
            #expect(scan.entries.map(\.context) == [.personal, .business, nil])
        }
    }

    @Test func fieldsFromCLIRecord() throws {
        try F.withDirectory { dir in
            let record = try F.sharedFixture("cli/call/meeting.json")
            try F.meeting("2026-11-28_090000_x", in: dir, record: record,
                          files: ["notes.md": Data("x".utf8), "transcript.json": Data("{".utf8),
                                  "far_remote.wav": F.audio(bytes: 3000)])
            let e = try #require(try library(dir).scan().entries.first)
            #expect(e.title == "Weekly \"sync\" \\ plan2")
            #expect(e.startedAt == iso("2026-11-28T08:00:00Z"))
            #expect(e.mode == .call)
            #expect(e.durationSeconds == 2712)
            #expect(e.hasRecord && e.hasEnded && e.recordProblem == nil)
            #expect(e.hasTranscript && e.hasNotes)
            #expect(e.audioBytes == 3000)
        }
    }

    @Test func titleStrippedAndEmptyIsNil() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z", title: "  Plan  "))
            try F.meeting("2026-11-02_100000_b", in: dir, record: rec("2026-11-02T10:00:00Z", title: ""))
            try F.meeting("2026-11-03_100000_c", in: dir, record: rec("2026-11-03T10:00:00Z", title: "  "))
            try F.meeting("2026-11-04_100000_d", in: dir, record: Data("{\"title\": 5}".utf8))
            let titles = Dictionary(uniqueKeysWithValues: try library(dir).scan().entries.map { ($0.folder.name, $0.title) })
            #expect(titles["2026-11-01_100000_a"] == .some("Plan"))
            #expect(titles["2026-11-02_100000_b"] == .some(nil))
            #expect(titles["2026-11-03_100000_c"] == .some(nil))
            #expect(titles["2026-11-04_100000_d"] == .some(nil))
        }
    }

    @Test func dateFallsBackToFolderName() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_x", in: dir, files: ["transcript.json": Data("{}".utf8)])
            try F.meeting("notes-old", in: dir, files: ["transcript.json": Data("{}".utf8)])
            let zone = TimeZone(secondsFromGMT: 3600)!
            let entries = try library(dir, zone: zone).scan().entries
            #expect(entries.first?.folder.name == "2026-11-28_090000_x")
            #expect(entries.first?.startedAt == iso("2026-11-28T08:00:00Z"))
            #expect(entries.last?.folder.name == "notes-old")
            #expect(entries.last?.startedAt == nil)
        }
    }

    @Test func modeNilWithoutRecordAndCallWhenMissing() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, files: ["transcript.json": Data("{}".utf8)])
            try F.meeting("2026-11-02_100000_b", in: dir, record: Data("{}".utf8))
            try F.meeting("2026-11-03_100000_c", in: dir, record: rec("2026-11-03T10:00:00Z"))
            let modes = Dictionary(uniqueKeysWithValues: try library(dir).scan().entries.map { ($0.folder.name, $0.mode) })
            #expect(modes["2026-11-01_100000_a"] == .some(nil))
            #expect(modes["2026-11-02_100000_b"] == .some(.call))
            #expect(modes["2026-11-03_100000_c"] == .some(.call))
        }
    }

    @Test func flagsFromFiles() throws {
        try F.withDirectory { dir in
            let base = ["transcript.json": Data("{}".utf8)]
            let cases: [(String, Data?, (LibraryEntry) -> [Bool])] = [
                ("notes.md", Data(), { [$0.hasNotes, $0.isIgnored, $0.hasTranscriptionJob, $0.hasSummaryJob] }),
                (".earshot-ignore", Data(), { [$0.hasNotes, $0.isIgnored, $0.hasTranscriptionJob, $0.hasSummaryJob] }),
                (".earmark.json", Data(), { [$0.hasNotes, $0.isIgnored, $0.hasTranscriptionJob, $0.hasSummaryJob] }),
                (".earmark-summary.json", Data(), { [$0.hasNotes, $0.isIgnored, $0.hasTranscriptionJob, $0.hasSummaryJob] }),
            ]
            for (i, c) in cases.enumerated() {
                let sub = dir.appendingPathComponent("case\(i)")
                try F.meeting("2026-11-0\(i + 1)_100000_x", in: sub, files: base.merging([c.0: Data()]) { a, _ in a })
                let e = try #require(try library(sub).scan().entries.first)
                var expected = [false, false, false, false]
                expected[i] = true
                #expect(c.2(e) == expected)
                #expect(e.hasTranscript)
            }
            // a directory named notes.md does not count
            let url = try F.meeting("2026-11-09_100000_x", in: dir.appendingPathComponent("dirs"), files: base)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("notes.md"), withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: url.appendingPathComponent(".earshot-ignore"), withIntermediateDirectories: false)
            let e = try #require(try library(dir.appendingPathComponent("dirs")).scan().entries.first)
            #expect(!e.hasNotes && !e.isIgnored)
        }
    }

    @Test func audioFilesAndBytesLikeCLIList() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, files: [
                "far_remote.wav": F.audio(bytes: 3000), "far_remote.flac": F.audio(bytes: 2000),
                "near_me.flac": F.audio(bytes: 500), "monitor_stereo.wav": F.audio(bytes: 700)])
            let e = try #require(try library(dir).scan().entries.first)
            #expect(e.audioFiles.map { "\($0.baseName).\($0.fileExtension)" }
                    == ["far_remote.wav", "far_remote.flac", "near_me.flac", "monitor_stereo.wav"])
            #expect(e.audioBytes == 6200)
            #expect(e.hasAudio)
            #expect(e.usableChannelAudio.count == 2)
        }
    }

    @Test func symlinkedAudioCountsTargetSize() throws {
        try F.withDirectory { dir in
            let target = dir.appendingPathComponent("elsewhere.flac")
            try F.audio(bytes: 5000).write(to: target)
            let url = try F.meeting("2026-11-01_100000_a", in: dir.appendingPathComponent("m"), files: ["transcript.json": Data("{}".utf8)])
            try FileManager.default.createSymbolicLink(at: url.appendingPathComponent("far_remote.flac"), withDestinationURL: target)
            let e = try #require(try library(dir.appendingPathComponent("m")).scan().entries.first)
            #expect(e.audioBytes == 5000)
        }
    }

    @Test func newestFirstAcrossLocations() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-05_100000_a", in: dir, record: rec("2026-11-05T10:00:00Z"))
            try F.meeting("2026-11-01_100000_b", in: dir.appendingPathComponent("business"), record: rec("2026-11-09T10:00:00Z"))
            try F.meeting("2026-11-07_100000_c", in: dir.appendingPathComponent("personal"), record: rec("2026-11-02T10:00:00Z"))
            // same time, ties by folder name descending
            try F.meeting("2026-11-03_100000_d", in: dir, record: rec("2026-11-03T10:00:00Z"))
            try F.meeting("2026-11-03_100000_e", in: dir, record: rec("2026-11-03T10:00:00Z"))
            try F.meeting("undated", in: dir, files: ["transcript.json": Data("{}".utf8)])
            let names = try library(dir).scan().entries.map(\.folder.name)
            #expect(names == ["2026-11-01_100000_b", "2026-11-05_100000_a", "2026-11-03_100000_e",
                              "2026-11-03_100000_d", "2026-11-07_100000_c", "undated"])
        }
    }

    @Test func startedAtBeatsFolderName() throws {
        try F.withDirectory { dir in
            // the name says Nov 2, the record says Nov 9; the other is Nov 5 both ways
            try F.meeting("2026-11-02_100000_a", in: dir, record: rec("2026-11-09T10:00:00Z"))
            try F.meeting("2026-11-05_100000_b", in: dir, record: rec("2026-11-05T10:00:00Z"))
            #expect(try library(dir).scan().entries.map(\.folder.name) == ["2026-11-02_100000_a", "2026-11-05_100000_b"])
        }
    }

    @Test func durationFromHeaderWhenRecordHasNone() throws {
        try F.withDirectory { dir in
            let flac = F.flacHeader(sampleRate: 16000, totalSamples: 480_000, padTo: 2048)
            let wav = F.wav(byteRate: 32000, dataBytes: 45 * 32000)
            try F.meeting("2026-11-01_100000_a", in: dir, files: ["far_remote.flac": flac, "transcript.json": Data("{}".utf8)])
            try F.meeting("2026-11-02_100000_b", in: dir, files: ["far_remote.flac": flac, "near_me.wav": wav])
            try F.meeting("2026-11-03_100000_c", in: dir, record: rec("2026-11-03T10:00:00Z", duration: 12),
                          files: ["far_remote.flac": flac, "near_me.wav": wav])
            let d = Dictionary(uniqueKeysWithValues: try library(dir).scan().entries.map { ($0.folder.name, $0.durationSeconds) })
            #expect(d["2026-11-01_100000_a"] == .some(30.0))
            #expect(d["2026-11-02_100000_b"] == .some(45.0))
            #expect(d["2026-11-03_100000_c"] == .some(12.0))
        }
    }

    @Test func duplicateRootsListedOnce() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z"))
            let scan = try library(dir, dir).scan()
            #expect(scan.entries.count == 1)
            #expect(scan.problems.isEmpty)
        }
    }

    @Test func multipleRoots() throws {
        try F.withDirectory { dir in
            let a = dir.appendingPathComponent("a"), b = dir.appendingPathComponent("b")
            try F.meeting("2026-11-01_100000_a", in: a, record: rec("2026-11-01T10:00:00Z"))
            try F.meeting("2026-11-02_100000_b", in: b.appendingPathComponent("business"), record: rec("2026-11-02T10:00:00Z"))
            let scan = try library(a, b).scan()
            #expect(scan.entries.map(\.context) == [.business, nil])
        }
    }

    @Test func entryForOneFolder() throws {
        try F.withDirectory { dir in
            let url = try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z"))
            let lib = library(dir)
            let (entry, problem) = lib.entry(for: url, context: nil)
            #expect(problem == nil)
            let scanned = try lib.scan().entries.first
            #expect(entry == scanned)
            let plain = try F.meeting("plain", in: dir, files: ["readme.txt": Data()])
            let (none, why) = lib.entry(for: plain, context: nil)
            #expect(none == nil)
            #expect(why?.kind == .notAMeeting)
            #expect(lib.entry(for: dir.appendingPathComponent("missing"), context: nil).0 == nil)
        }
    }

    @Test func nonMeetingFolderReported() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z"))
            try F.meeting("stuff", in: dir, files: ["readme.txt": Data()])
            let scan = try library(dir).scan()
            #expect(scan.entries.count == 1)
            #expect(scan.problems.map(\.kind) == [.notAMeeting])
            #expect(scan.problems.first?.description == "stuff: not a meeting folder")
        }
    }

    @Test func hiddenAndFilesIgnoredSilently() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: rec("2026-11-01T10:00:00Z"))
            try F.meeting(".cache", in: dir, files: ["x": Data()])
            try Data().write(to: dir.appendingPathComponent("x.txt"))
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("business"), withIntermediateDirectories: false)
            let scan = try library(dir).scan()
            #expect(scan.entries.count == 1)
            #expect(scan.problems.isEmpty)
        }
    }

    @Test func unreadableRecordListedAndReported() throws {
        try F.withDirectory { dir in
            let bad: [Data] = [Data("{".utf8), Data("[1]".utf8), Data([0xFF, 0xFE, 0x41]),
                               Data([0xEF, 0xBB, 0xBF]) + Data("{\"title\": \"SECRET-BODY\"}".utf8)]
            for (i, data) in bad.enumerated() {
                let sub = dir.appendingPathComponent("r\(i)")
                try F.meeting("2026-11-28_090000_x", in: sub, record: data, files: ["far_remote.flac": flac2k])
                let scan = try library(sub, zone: TimeZone(secondsFromGMT: 0)!).scan()
                let e = try #require(scan.entries.first)
                #expect(e.recordProblem != nil)
                #expect(e.title == nil)
                #expect(e.startedAt == iso("2026-11-28T09:00:00Z"))
                #expect(scan.problems.count == 1)
                guard case .unreadable(let file, _) = scan.problems[0].kind else { Issue.record("kind"); continue }
                #expect(file == "meeting.json")
                #expect(!scan.problems[0].description.contains("SECRET"))
            }
        }
    }

    @Test func missingRootReported() throws {
        try F.withDirectory { dir in
            let missing = dir.appendingPathComponent("nope")
            let file = dir.appendingPathComponent("afile")
            try Data().write(to: file)
            let good = dir.appendingPathComponent("good")
            try F.meeting("2026-11-01_100000_a", in: good, record: rec("2026-11-01T10:00:00Z"))
            let scan = try library(missing, file, good).scan()
            #expect(scan.problems.filter { $0.kind == .locationUnreadable }.map(\.url.lastPathComponent) == ["nope", "afile"])
            #expect(scan.entries.count == 1)
        }
    }

    @Test func missingContextFolderSilent() throws {
        try F.withDirectory { dir in
            let scan = try library(dir).scan()
            #expect(scan.entries.isEmpty && scan.problems.isEmpty)
            // a business that is a file is a problem
            try Data().write(to: dir.appendingPathComponent("business"))
            #expect(try library(dir).scan().problems.map(\.kind) == [.locationUnreadable])
        }
    }

    @Test func cancelStopsScan() throws {
        try F.withDirectory { dir in
            for i in 1...5 { try F.meeting("2026-11-0\(i)_100000_a", in: dir, record: rec("2026-11-0\(i)T10:00:00Z")) }
            var calls = 0
            #expect(throws: CancellationError.self) {
                _ = try library(dir).scan(isCancelled: { calls += 1; return calls >= 4 })
            }
        }
    }
}
