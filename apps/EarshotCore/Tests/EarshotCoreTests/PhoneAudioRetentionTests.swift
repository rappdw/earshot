import Foundation
import Testing
import EarshotCore

struct PhoneAudioRetentionTests {
    private let day: TimeInterval = 86_400
    private let utc = TimeZone(secondsFromGMT: 0)!

    private struct Harness {
        let world: ShareWorld
        let clock: FakeClock
        let sink: MemoryLogSink
        let retention: PhoneAudioRetention
    }

    private func harness(removeFile: (@Sendable (URL) throws -> Void)? = nil) throws -> Harness {
        let world = try ShareWorld()
        let clock = FakeClock()
        let sink = MemoryLogSink()
        let logger = AppLogger(category: "test", sink: sink)
        let retention: PhoneAudioRetention
        if let removeFile {
            retention = PhoneAudioRetention(root: world.root, clock: clock, timeZone: utc, logger: logger,
                                            removeFile: removeFile)
        } else {
            retention = PhoneAudioRetention(root: world.root, clock: clock, timeZone: utc, logger: logger)
        }
        return Harness(world: world, clock: clock, sink: sink, retention: retention)
    }

    private func started(_ clock: FakeClock, daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: clock.now().addingTimeInterval(-daysAgo * day))
    }

    private func exists(_ folder: MeetingFolder, _ file: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.fileURL(file).path)
    }

    private func transcribed(_ h: Harness, name: String = ShareWorld.name, daysAgo: Double = 15,
                             extra: [String: Data] = [:]) throws -> MeetingFolder {
        var files = ShareWorld.fullFiles(startedAt: started(h.clock, daysAgo: daysAgo))
        files["monitor_stereo.wav"] = Data(count: 20)
        for (key, value) in extra { files[key] = value }
        return try h.world.meeting(name, files: files)
    }

    @Test func expiredAudioIsDeleted() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h)
        let kept = ["meeting.json", "transcript.json", "transcript.md", "notes.md"]
        var before: [String: Data] = [:]
        for file in kept { before[file] = try Data(contentsOf: folder.fileURL(file)) }
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport(meetings: [ShareWorld.name], deletedFiles: 2, failedFiles: 0))
        #expect(!exists(folder, "far_remote.flac"))
        #expect(!exists(folder, "monitor_stereo.wav"))
        for file in kept {
            let after = try Data(contentsOf: folder.fileURL(file))
            #expect(after == before[file])
        }
    }

    @Test func recentAudioIsKept() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h, daysAgo: 13)
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport())
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func zeroDaysDeletesNothing() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h, daysAgo: 400)
        let report = await h.retention.sweep(days: 0)
        #expect(report == RetentionSweepReport())
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func sweepIfDueRunsOncePerDay() async throws {
        let h = try harness()
        defer { h.world.remove() }
        #expect(await h.retention.lastSweep == nil)
        let first = try transcribed(h, name: "2026-11-01_090000_one")
        let firstReport = await h.retention.sweepIfDue(days: 14)
        #expect(firstReport?.deletedFiles == 2)
        #expect(!exists(first, "far_remote.flac"))
        #expect(await h.retention.lastSweep == h.clock.now())

        let second = try transcribed(h, name: "2026-11-02_090000_two")
        #expect(await h.retention.sweepIfDue(days: 14) == nil)
        #expect(exists(second, "far_remote.flac"))

        h.clock.advance(by: 86_400)
        let secondReport = await h.retention.sweepIfDue(days: 14)
        #expect(secondReport?.meetings == ["2026-11-02_090000_two"])
        #expect(!exists(second, "far_remote.flac"))
    }

    @Test func untranscribedAudioIsKept() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let old = started(h.clock, daysAgo: 100)
        let plain = try h.world.meeting("2026-08-01_090000_plain",
                                        files: ["meeting.json": ShareWorld.record(startedAt: old),
                                                "far_remote.flac": Data(count: 10)])
        let ignored = try h.world.meeting("2026-08-02_090000_ignored",
                                          files: ["meeting.json": ShareWorld.record(startedAt: old),
                                                  "far_remote.flac": Data(count: 10), ".earshot-ignore": Data()])
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport())
        #expect(exists(plain, "far_remote.flac"))
        #expect(exists(ignored, "far_remote.flac"))
    }

    @Test(arguments: ["submitting", "waiting", "done", "deleting"])
    func transcriptionStateKeepsAudio(phase: String) async throws {
        let h = try harness()
        defer { h.world.remove() }
        let state = "{\"jobs\": {\"far\": {\"job_id\": \"3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01\", \"key\": \"k\", \"phase\": \"\(phase)\"}}}"
        let folder = try transcribed(h, daysAgo: 100, extra: [".earmark.json": ShareWorld.text(state)])
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport())
        #expect(exists(folder, "far_remote.flac"))
        try FileManager.default.removeItem(at: folder.fileURL(".earmark.json"))
        let after = await h.retention.sweep(days: 14)
        #expect(after.deletedFiles == 2)
        #expect(!exists(folder, "far_remote.flac"))
    }

    @Test func unfinishedRecordingIsKept() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h, daysAgo: 100, extra: [RecordingFinisher.markerFileName: Data()])
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport())
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func summaryJobDoesNotNeedAudio() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let state = ShareWorld.text("{\"job_id\": \"3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01\", \"key\": \"k\", \"phase\": \"waiting\"}")
        let folder = try transcribed(h, daysAgo: 30, extra: [".earmark-summary.json": state])
        let transcriptText = String(decoding: try Data(contentsOf: folder.fileURL("transcript.md")), as: UTF8.self)
        let report = await h.retention.sweep(days: 14)
        #expect(report.deletedFiles == 2)
        #expect(!exists(folder, "far_remote.flac"))
        let after = try Data(contentsOf: folder.fileURL(".earmark-summary.json"))
        #expect(after == state)
        let input = try folder.summaryInput()
        #expect(input == transcriptText.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    @Test func heldMeetingIsSkippedUntilReleased() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h)
        let retention = h.retention
        let during = await retention.whileHolding(ShareWorld.name) { await retention.sweep(days: 14) }
        #expect(during == RetentionSweepReport())
        #expect(exists(folder, "far_remote.flac"))
        let after = await retention.sweep(days: 14)
        #expect(after.deletedFiles == 2)
        #expect(!exists(folder, "far_remote.flac"))
    }

    @Test func holdOnOneMeetingLeavesAnotherSwept() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let held = try transcribed(h, name: "2026-11-01_090000_held")
        let other = try transcribed(h, name: "2026-11-02_090000_other")
        let retention = h.retention
        let during = await retention.whileHolding("2026-11-01_090000_held") { await retention.sweep(days: 14) }
        #expect(during.meetings == ["2026-11-02_090000_other"])
        #expect(exists(held, "far_remote.flac"))
        #expect(!exists(other, "far_remote.flac"))
    }

    private struct Boom: Error {}

    @Test func holdIsReleasedWhenWorkThrows() async throws {
        let h = try harness()
        defer { h.world.remove() }
        let folder = try transcribed(h)
        let retention = h.retention
        var threw = false
        do {
            try await retention.whileHolding(ShareWorld.name) { () async throws -> Int in throw Boom() }
        } catch {
            threw = error is Boom
        }
        #expect(threw)
        let report = await retention.sweep(days: 14)
        #expect(report.deletedFiles == 2)
        #expect(!exists(folder, "far_remote.flac"))
    }

    @Test func failedRemovalIsRetried() async throws {
        let h = try harness(removeFile: { _ in throw Boom() })
        defer { h.world.remove() }
        let folder = try transcribed(h)
        let first = await h.retention.sweep(days: 14)
        #expect(first == RetentionSweepReport(meetings: [], deletedFiles: 0, failedFiles: 2))
        #expect(exists(folder, "far_remote.flac"))
        let second = PhoneAudioRetention(root: h.world.root, clock: h.clock, timeZone: utc,
                                         logger: AppLogger(category: "test", sink: h.sink))
        let retry = await second.sweep(days: 14)
        #expect(retry.deletedFiles == 2)
        #expect(!exists(folder, "far_remote.flac"))
    }

    @Test func logsCarryCountsOnly() async throws {
        let h = try harness()
        defer { h.world.remove() }
        _ = try transcribed(h)
        await h.retention.sweep(days: 14)
        let failing = try harness(removeFile: { _ in throw Boom() })
        defer { failing.world.remove() }
        _ = try transcribed(failing)
        await failing.retention.sweep(days: 14)
        #expect(h.sink.entries.map(\.message) == ["audio retention removed 2 files from 1 meetings"])
        #expect(failing.sink.entries.map(\.message) == ["audio retention could not remove 2 files"])
        for entry in h.sink.entries + failing.sink.entries {
            #expect(!entry.message.contains("weekly"))
            #expect(!entry.message.contains("Weekly"))
            #expect(!entry.message.contains("2026"))
        }
    }

    @Test func missingRootGivesAnEmptyReport() async throws {
        let h = try harness()
        defer { h.world.remove() }
        try FileManager.default.removeItem(at: h.world.root)
        let report = await h.retention.sweep(days: 14)
        #expect(report == RetentionSweepReport())
        #expect(await h.retention.lastSweep == h.clock.now())
    }
}
