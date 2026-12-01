import Foundation
import Testing
import EarshotCore

struct RecordingFinisherTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func entries(_ record: MeetingRecord) -> [String] { record.json.entries.map(\.key) }

    private func names(_ folder: MeetingFolder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
    }

    /// A recording that was started and given audio, then left as a kill leaves it.
    private func killed(_ h: RecorderHarness, seconds: Double) throws -> MeetingFolder {
        let folder = try h.recorder.start(title: "Weekly sync")
        h.recorder.append(sineSamples(seconds: seconds))
        return folder
    }

    @Test func finishEncodesAndRemovesWAV() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "Weekly sync")
        h.recorder.append(sineSamples(seconds: 3))
        _ = h.recorder.stop()
        let before = try h.record(in: folder.name)
        let wavData = try Data(contentsOf: folder.fileURL("far_remote.wav")).dropFirst(44)

        let outcome = try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc)
        #expect(outcome == .encoded(frames: 48_000))
        #expect(try Data(contentsOf: folder.fileURL("far_remote.flac")) == Data("fLaC".utf8) + wavData)
        #expect(names(folder) == ["far_remote.flac", "meeting.json"])
        let after = try h.record(in: folder.name)
        #expect(after.files == MeetingRecord.Files(farRemote: "far_remote.flac"))
        #expect(entries(after) == entries(before))
        for key in entries(before) where key != "files" {
            #expect(after.json[key] == before.json[key], "\(key) changed")
        }
    }

    @Test func finishTwiceIsAlreadyFinished() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 1)
        _ = h.recorder.stop()
        #expect(try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc) == .encoded(frames: 16_000))
        #expect(try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc) == .alreadyFinished)
        #expect(h.encoder.calls.count == 1)
    }

    @Test func encodeFailureKeepsWAV() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 1)
        _ = h.recorder.stop()
        h.encoder.set(mode: .fail)
        #expect(try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc) == .keptWAV(.encodeFailed))
        #expect(names(folder) == ["far_remote.wav", "meeting.json"])
        #expect(try h.record(in: folder.name).files?.farRemote == "far_remote.wav")
    }

    @Test func lengthMismatchKeepsWAV() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 2)
        _ = h.recorder.stop()
        h.encoder.set(mode: .returnFrames(32_000 - 1601))
        #expect(try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc) == .keptWAV(.lengthMismatch))
        #expect(names(folder) == ["far_remote.wav", "meeting.json"])
        #expect(try h.record(in: folder.name).files?.farRemote == "far_remote.wav")

        let second = try killed(h, seconds: 2)
        _ = h.recorder.stop()
        h.encoder.set(mode: .returnFrames(32_000 - 1600))
        #expect(try RecordingFinisher.finish(second, encoder: h.encoder, timeZone: utc) == .encoded(frames: 32_000))
    }

    @Test func killedRecordingIsValidBeforeRecovery() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 2.5)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("far_remote.wav")) == 2.5)
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: utc).scan()
        #expect(scan.entries.count == 1)
        #expect(scan.entries.first?.title == "Weekly sync")
    }

    @Test func recoverFinishesKilledRecording() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 2.5)
        let wav = folder.fileURL("far_remote.wav")
        let handle = try FileHandle(forWritingTo: wav)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([1, 2, 3]))
        try handle.close()
        let modified = FakeClock.defaultStart.addingTimeInterval(40)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: wav.path)

        let recovered = RecordingFinisher.recover(in: h.root, excluding: nil, encoder: h.encoder, timeZone: utc)
        #expect(recovered == [RecoveredRecording(folderName: folder.name, outcome: .encoded(frames: 40_001),
                                                 wasCutShort: true)])
        let record = try h.record(in: folder.name)
        #expect(record.endedAt == modified)
        #expect(record.durationSeconds == 2)
        #expect(record.stopReason == "interrupted")
        #expect(record.files?.farRemote == "far_remote.flac")

        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: utc).scan()
        let entry = try #require(scan.entries.first)
        #expect(entry.hasEnded)
        #expect(MeetingFolder(url: entry.folder.url).audio(.far)?.lastPathComponent == "far_remote.flac")
        let pending = LibraryPending.select(from: scan.entries, now: modified.addingTimeInterval(3600))
        #expect(pending.meetings.count == 1)
    }

    enum Interrupted: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case endedWithWAVAndStaleTemp, wavAndFLAC, flacOnly, noAudio, headerOnlyWAV
        var testDescription: String { rawValue }
        var gone: Bool { self == .noAudio || self == .headerOnlyWAV }
    }

    @Test(arguments: Interrupted.allCases)
    func recoverAfterKillDuringFinish(_ state: Interrupted) throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let url = h.root.appendingPathComponent("2026-11-28_090000_x", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = MeetingFolder(url: url)
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        func writeWAV(frames: Int) throws {
            let w = try WAVRecordingWriter(creating: folder.fileURL("far_remote.wav"))
            try w.append(sineSamples(seconds: Double(frames) / 16_000))
            try w.close()
        }
        var record = MeetingRecord.newRecording(
            title: "x", mode: .inPerson, profile: "iphone", farDevice: "d", nearDevice: nil,
            sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: FakeClock.defaultStart,
            endedAt: nil, durationSeconds: nil, stopReason: nil,
            files: MeetingRecord.Files(farRemote: "far_remote.wav"), timeZone: utc)
        switch state {
        case .endedWithWAVAndStaleTemp:
            record.setEnded(at: FakeClock.defaultStart.addingTimeInterval(1), durationSeconds: 1,
                            stopReason: "manual", timeZone: utc)
            try folder.writeRecord(record)
            try writeWAV(frames: 16_000)
            try Data("junk".utf8).write(to: folder.fileURL(".far_remote.flac.tmp-X.flac"))
        case .wavAndFLAC:
            try folder.writeRecord(record)
            try writeWAV(frames: 16_000)
            try Data("old".utf8).write(to: folder.fileURL("far_remote.flac"))
        case .flacOnly:
            try folder.writeRecord(record)
            try Data("fLaC".utf8).write(to: folder.fileURL("far_remote.flac"))
        case .noAudio:
            break
        case .headerOnlyWAV:
            try writeWAV(frames: 0)
        }

        let results = RecordingFinisher.recover(in: h.root, excluding: nil, encoder: h.encoder, timeZone: utc)
        #expect(results.count == 1)
        if state.gone {
            #expect(results.first?.outcome == .discarded)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        } else {
            guard case .encoded? = results.first?.outcome else {
                Issue.record("expected encoded")
                return
            }
            let left = names(folder)
            #expect(!left.contains(RecordingFinisher.markerFileName))
            #expect(!left.contains { $0.hasPrefix(RecordingFinisher.temporaryFLACPrefix) })
            #expect(!left.contains("far_remote.wav"))
            #expect(left.contains("far_remote.flac"))
            #expect(try folder.readRecord()?.files?.farRemote == "far_remote.flac")
        }
    }

    @Test func recoverWithoutRecordWritesOne() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 1)
        try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
        let wav = folder.fileURL("far_remote.wav")
        let modified = FakeClock.defaultStart.addingTimeInterval(20)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: wav.path)
        let results = RecordingFinisher.recover(in: h.root, excluding: nil, encoder: h.encoder, timeZone: utc)
        #expect(results.first?.outcome == .encoded(frames: 16_000))
        #expect(results.first?.wasCutShort == true)
        let record = try h.record(in: folder.name)
        #expect(record.mode == .inPerson)
        #expect(record.profile == "iphone")
        #expect(record.startedAt == FakeClock.defaultStart)
        #expect(record.endedAt == modified)
        #expect(record.durationSeconds == 1)
        #expect(record.stopReason == "interrupted")
        #expect(record.files?.farRemote == "far_remote.flac")
    }

    @Test func recoverLeavesUnmarkedFolders() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let fm = FileManager.default
        try fm.createDirectory(at: h.root, withIntermediateDirectories: true)
        func make(_ name: String, marker: Bool, record: Bool) throws -> MeetingFolder {
            let url = h.root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            let folder = MeetingFolder(url: url)
            let w = try WAVRecordingWriter(creating: folder.fileURL("far_remote.wav"))
            try w.append(sineSamples(seconds: 1))
            try w.close()
            if marker { try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName)) }
            if record { try Data("{\"mode\": \"call\", \"ended_at\": \"2026-01-01T00:00:00+0000\"}\n".utf8).write(to: folder.fileURL("meeting.json")) }
            return folder
        }
        let cli = try make("2026-11-27_090000_cli", marker: false, record: true)
        let hidden = try make(".2026-11-27_100000_hidden", marker: true, record: false)
        let excluded = try make("2026-11-27_110000_active", marker: true, record: false)
        func snapshot(_ f: MeetingFolder) throws -> [String: Data] {
            var out: [String: Data] = [:]
            for n in try fm.contentsOfDirectory(atPath: f.url.path) { out[n] = try Data(contentsOf: f.fileURL(n)) }
            return out
        }
        let before = [try snapshot(cli), try snapshot(hidden), try snapshot(excluded)]
        let results = RecordingFinisher.recover(in: h.root, excluding: excluded.name, encoder: h.encoder, timeZone: utc)
        #expect(results.isEmpty)
        #expect(h.encoder.calls.isEmpty)
        #expect(try [snapshot(cli), snapshot(hidden), snapshot(excluded)] == before)
    }

    @Test func unreadableRecordIsLeftAlone() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, seconds: 1)
        try Data("not json".utf8).write(to: folder.fileURL("meeting.json"))
        let results = RecordingFinisher.recover(in: h.root, excluding: nil, encoder: h.encoder, timeZone: utc)
        guard case .encoded? = results.first?.outcome else {
            Issue.record("expected encoded")
            return
        }
        #expect(results.first?.wasCutShort == false)
        #expect(try Data(contentsOf: folder.fileURL("meeting.json")) == Data("not json".utf8))
    }

    @Test func foreignWAVIsKeptAndUnmarked() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let url = h.root.appendingPathComponent("2026-11-27_090000_cli", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = MeetingFolder(url: url)
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let bytes = Data(repeating: 9, count: 100)
        try bytes.write(to: folder.fileURL("far_remote.wav"))
        #expect(try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc) == .keptWAV(.notARecording))
        #expect(try Data(contentsOf: folder.fileURL("far_remote.wav")) == bytes)
        #expect(!RecordingFinisher.isUnfinished(folder))
    }
}
