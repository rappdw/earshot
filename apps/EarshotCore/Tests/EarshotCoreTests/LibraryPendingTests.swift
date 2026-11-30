import Foundation
import Testing
import EarshotCore

struct LibraryPendingTests {
    private typealias F = LibraryFixtures
    private let now = F.now

    private func finished(_ started: String = "2026-11-01T10:00:00Z", mode: String? = "call", duration: Double? = 60) -> Data {
        F.record(title: nil, mode: mode, startedAt: started, endedAt: "2026-11-01T11:00:00Z", durationSec: duration)
    }

    private func pending(_ dir: URL, includeIgnored: Bool = false, recording: Set<String> = []) throws -> PendingList {
        LibraryPending.select(from: try library(dir).scan().entries, now: now,
                              includeIgnored: includeIgnored, recording: recording)
    }

    private func names(_ list: PendingList) -> [String] { list.meetings.map(\.entry.folder.name) }

    @Test func selectsAudioWithoutTranscript() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_has", in: dir, record: finished(),
                          files: ["far_remote.flac": F.audio(bytes: 2048), "transcript.json": Data("{}".utf8)])
            try F.meeting("2026-11-02_100000_none", in: dir, record: finished())
            try F.meeting("2026-11-03_100000_in", in: dir, record: finished(), files: ["far_remote.flac": F.audio(bytes: 2048)])
            #expect(try names(pending(dir)) == ["2026-11-03_100000_in"])
        }
    }

    @Test func tinyAudioIsNotAudio() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: finished(), files: ["far_remote.flac": F.audio(bytes: 1023)])
            try F.meeting("2026-11-02_100000_b", in: dir, record: finished(),
                          files: ["far_remote.flac": F.audio(bytes: 1024), "near_me.wav": F.audio(bytes: 100)])
            try F.meeting("2026-11-03_100000_c", in: dir, record: finished(), files: ["monitor_stereo.wav": F.audio(bytes: 5000)])
            let list = try pending(dir)
            #expect(names(list) == ["2026-11-02_100000_b"])
            #expect(list.meetings[0].audioBytes == 1024)
            #expect(list.meetings[0].audio.count == 1)
        }
    }

    @Test func nearOnlyAudioCounts() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: finished(), files: ["near_me.wav": F.audio(bytes: 4000)])
            #expect(try pending(dir).meetings.count == 1)
        }
    }

    @Test func ignoredHiddenAndCounted() throws {
        try F.withDirectory { dir in
            for n in ["a", "b"] {
                try F.meeting("2026-11-01_100000_\(n)", in: dir, record: finished(),
                              files: ["far_remote.flac": F.audio(bytes: 2048), ".earshot-ignore": Data()])
            }
            try F.meeting("2026-11-02_100000_c", in: dir, record: finished(), files: ["far_remote.flac": F.audio(bytes: 2048)])
            let hidden = try pending(dir)
            #expect(names(hidden) == ["2026-11-02_100000_c"])
            #expect(hidden.hiddenIgnoredCount == 2)
            let all = try pending(dir, includeIgnored: true)
            #expect(all.meetings.count == 3)
            #expect(all.meetings.filter(\.isIgnored).count == 2)
            #expect(all.hiddenIgnoredCount == 0)
        }
    }

    @Test func ignoredButTranscribedNotCounted() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: finished(),
                          files: ["far_remote.flac": F.audio(bytes: 2048), ".earshot-ignore": Data(), "transcript.json": Data("{}".utf8)])
            #expect(try pending(dir).hiddenIgnoredCount == 0)
        }
    }

    @Test func stillRecordingWithoutRecord() throws {
        try F.withDirectory { dir in
            let audio = ["far_remote.flac": F.audio(bytes: 2048)]
            try F.meeting("2026-11-01_100000_fresh", in: dir, files: audio, modifiedAt: ["far_remote.flac": now - 599])
            try F.meeting("2026-11-02_100000_edge", in: dir, files: audio, modifiedAt: ["far_remote.flac": now - 600])
            try F.meeting("2026-11-03_100000_future", in: dir, files: audio, modifiedAt: ["far_remote.flac": now + 30])
            #expect(try names(pending(dir)) == ["2026-11-02_100000_edge"])
        }
    }

    @Test func stillRecordingWithUnfinishedRecord() throws {
        try F.withDirectory { dir in
            let audio = ["far_remote.flac": F.audio(bytes: 2048)]
            let open = F.record(title: nil, startedAt: "2026-11-01T10:00:00Z", endedAt: nil, durationSec: nil)
            try F.meeting("2026-11-01_100000_open", in: dir, record: open, files: audio, modifiedAt: ["far_remote.flac": now - 5])
            try F.meeting("2026-11-02_100000_done", in: dir, record: finished(), files: audio, modifiedAt: ["far_remote.flac": now - 5])
            #expect(try names(pending(dir)) == ["2026-11-02_100000_done"])
        }
    }

    @Test func unreadableRecordCountsAsFinished() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: Data("{".utf8),
                          files: ["far_remote.flac": F.audio(bytes: 2048)], modifiedAt: ["far_remote.flac": now - 5])
            let list = try pending(dir)
            #expect(list.meetings.count == 1)
            #expect(list.meetings[0].mode == .call)
        }
    }

    @Test func recordingSetAlwaysExcludes() throws {
        try F.withDirectory { dir in
            let url = try F.meeting("2026-11-01_100000_a", in: dir, record: finished(),
                                    files: ["far_remote.flac": F.audio(bytes: 2048)], modifiedAt: ["far_remote.flac": now - 99999])
            let id = url.standardizedFileURL.path
            #expect(try pending(dir).meetings.count == 1)
            #expect(try pending(dir, recording: [id]).meetings.isEmpty)
        }
    }

    @Test func modeAndDuration() throws {
        try F.withDirectory { dir in
            let flac = F.flacHeader(sampleRate: 16000, totalSamples: 480_000, padTo: 2048)
            try F.meeting("2026-11-01_100000_a", in: dir, record: finished(mode: "in-person"), files: ["far_remote.flac": flac])
            try F.meeting("2026-11-02_100000_b", in: dir, record: finished(mode: nil, duration: nil), files: ["far_remote.flac": flac])
            try F.meeting("2026-11-03_100000_c", in: dir, files: ["far_remote.wav": F.wav(byteRate: 32000, dataBytes: 64000, declaredDataSize: 0)],
                          modifiedAt: ["far_remote.wav": now - 9999])
            let byName = Dictionary(uniqueKeysWithValues: try pending(dir).meetings.map { ($0.entry.folder.name, $0) })
            #expect(byName["2026-11-01_100000_a"]?.mode == .inPerson)
            #expect(byName["2026-11-01_100000_a"]?.durationSeconds == 60)
            #expect(byName["2026-11-02_100000_b"]?.mode == .call)
            #expect(byName["2026-11-02_100000_b"]?.durationSeconds == 30)
            #expect(byName["2026-11-03_100000_c"]?.mode == .call)
            #expect(byName["2026-11-03_100000_c"]?.durationSeconds == 2)
        }
    }

    @Test func keepsScanOrder() throws {
        try F.withDirectory { dir in
            for d in ["01", "03", "02"] {
                try F.meeting("2026-11-\(d)_100000_x", in: dir, record: finished("2026-11-\(d)T10:00:00Z"),
                              files: ["far_remote.flac": F.audio(bytes: 2048)])
            }
            #expect(try names(pending(dir)) == ["2026-11-03_100000_x", "2026-11-02_100000_x", "2026-11-01_100000_x"])
        }
    }

    @Test func transcriptionJobStillPending() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-01_100000_a", in: dir, record: finished(),
                          files: ["far_remote.flac": F.audio(bytes: 2048), ".earmark.json": Data("{}".utf8)])
            let list = try pending(dir)
            #expect(list.meetings.count == 1)
            #expect(list.meetings[0].entry.hasTranscriptionJob)
        }
    }
}
