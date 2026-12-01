import Foundation
import Testing
import EarshotCore

// Skipped when EARSHOT_SKIP_SCALE_TESTS is 1. apps/ci/check-core.sh and
// check-apple.sh set it for the main run, then run this suite alone.
@Suite(.serialized,
       .disabled(if: ProcessInfo.processInfo.environment["EARSHOT_SKIP_SCALE_TESTS"] == "1",
                 "timed scale tests; the check scripts run them alone after the main run"))
struct LibraryScaleTests {
    private typealias F = LibraryFixtures

    private func stamp(_ i: Int) -> String {
        // 2000 distinct minutes on 2026-11-01 and later days
        let day = 1 + i / 1440, minute = i % 1440
        func p(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "2026-11-\(p(day))_\(p(minute / 60))\(p(minute % 60))00"
    }

    private func isoStart(_ i: Int) -> String {
        let s = stamp(i)   // YYYY-MM-DD_HHMMSS
        let date = String(s.prefix(10))
        let hour = String(s.dropFirst(11).prefix(2))
        let minute = String(s.dropFirst(13).prefix(2))
        return "\(date)T\(hour):\(minute):00Z"
    }

    @Test func scan2000Meetings() throws {
        try F.withDirectory { dir in
            let flacReal = F.flacHeader(sampleRate: 16000, totalSamples: 160_000, padTo: 2048)
            for i in 0..<2000 {
                let parent = dir.appendingPathComponent(i % 2 == 0 ? "business" : "personal")
                let name = stamp(i) + "_m\(i)"
                let started = isoStart(i)
                let withDuration = i % 10 != 0
                try F.meeting(name, in: parent,
                              record: F.record(title: "Meeting \(i)", startedAt: started, endedAt: started,
                                               durationSec: withDuration ? 60 : nil),
                              files: ["far_remote.flac": withDuration ? F.audio(bytes: 2048) : flacReal,
                                      "transcript.json": Data("{}".utf8), "notes.md": Data("x".utf8)])
            }
            let lib = library(dir)
            var scan: LibraryScan?
            let elapsed = try ContinuousClock().measure { scan = try lib.scan() }
            let result = try #require(scan)
            #expect(elapsed < .seconds(5))
            #expect(result.entries.count == 2000)
            #expect(result.problems.isEmpty)
            let dates = result.entries.compactMap(\.startedAt)
            #expect(dates.count == 2000)
            #expect(dates == dates.sorted(by: >))
            #expect(result.entries.filter { $0.durationSeconds == 10 }.count == 200)
        }
    }

    @Test func listDoesNotParseTranscripts() throws {
        try F.withDirectory { dir in
            for i in 0..<200 {
                try F.meeting(stamp(i) + "_t", in: dir,
                              files: ["transcript.json": Data("{".utf8), "notes.md": Data([0xFF, 0xFE])])
            }
            let scan = try library(dir).scan()
            #expect(scan.problems.isEmpty)
            #expect(scan.entries.count == 200)
            #expect(scan.entries.allSatisfy { $0.hasTranscript && $0.hasNotes })
        }
    }

    @Test func search2000Meetings() throws {
        try F.withDirectory { dir in
            var expected = 0
            for i in 0..<2000 {
                let hit = i % 100 == 0
                if hit { expected += 2 }
                let segments = (0..<20).map { (speaker: "Alex", start: Double($0), text: hit && $0 == 7 ? "we met the Quokka plan" : "plain words \($0)") }
                let lines = (0..<10).map { hit && $0 == 3 ? "QUOKKA noted" : "note line \($0)" }
                try F.meeting(stamp(i) + "_s\(i)", in: dir,
                              files: ["transcript.json": F.transcriptJSON(segments: segments),
                                      "notes.md": Data(lines.joined(separator: "\n").utf8)])
            }
            let lib = library(dir)
            var results: LibrarySearchResults?
            let elapsed = try ContinuousClock().measure { results = try lib.search("quokka", limit: 0) }
            let r = try #require(results)
            #expect(elapsed < .seconds(10))
            #expect(r.hitCount == expected)
            #expect(r.results.count == 20)
            #expect(r.problems.isEmpty)
        }
    }
}
