import Foundation
import Testing
import EarshotCore

struct MacRecordingFinisherTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let started = FakeClock.defaultStart

    private func names(_ folder: MeetingFolder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
    }

    private func keys(_ record: MeetingRecord) -> [String] { record.json.entries.map(\.key) }

    /// A call recording that is stopped, as the app leaves it before finishing.
    private func stopped(_ h: MacRecorderHarness, near: Double, far: Double,
                         mode: CaptureMode = .call) throws -> MeetingFolder {
        let folder = try h.recorder.start(h.request(mode: mode))
        if mode == .call { h.push(seconds: near, channel: .near) }
        h.push(seconds: far, channel: .far)
        h.clock.advance(by: 5)
        _ = h.recorder.stop()
        return folder
    }

    /// A recording that was never stopped, as a kill leaves it.
    private func killed(_ h: MacRecorderHarness, near: Double, far: Double,
                        mode: CaptureMode = .call) throws -> MeetingFolder {
        let folder = try h.recorder.start(h.request(mode: mode))
        if mode == .call { h.push(seconds: near, channel: .near) }
        h.push(seconds: far, channel: .far)
        return folder
    }

    private func finish(_ h: MacRecorderHarness, _ folder: MeetingFolder) throws -> MacFinishOutcome {
        try MacRecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc, now: h.clock.now())
    }

    private func dataBytes(_ url: URL) throws -> Data {
        try Data(contentsOf: url).dropFirst(WAVRecording.headerSize)
    }

    @Test func finishEncodesBothChannels() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 3)
        let before = try h.record(at: folder)
        let nearData = try dataBytes(folder.fileURL("near_me.wav"))
        let farData = try dataBytes(folder.fileURL("far_remote.wav"))

        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.near: .encoded(frames: 16_000), .far: .encoded(frames: 48_000)]))
        #expect(try Data(contentsOf: folder.fileURL("near_me.flac")) == Data("fLaC".utf8) + nearData)
        #expect(try Data(contentsOf: folder.fileURL("far_remote.flac")) == Data("fLaC".utf8) + farData)
        #expect(names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
        let after = try h.record(at: folder)
        #expect(after.files == MeetingRecord.Files(farRemote: "far_remote.flac", nearMe: "near_me.flac",
                                                   monitorStereo: nil))
        #expect(keys(after) == keys(before))
        for key in keys(before) where key != "files" {
            #expect(after.json[key] == before.json[key], "a field other than files changed")
        }
    }

    @Test func finishInPersonEncodesFarOnly() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 0, far: 2, mode: .inPerson)
        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.far: .encoded(frames: 32_000)]))
        #expect(names(folder) == ["far_remote.flac", "meeting.json"])
        let record = try h.record(at: folder)
        #expect(record.files == MeetingRecord.Files(farRemote: "far_remote.flac", nearMe: nil, monitorStereo: nil))
    }

    @Test func finishTwiceIsAlreadyFinished() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 1)
        _ = try finish(h, folder)
        #expect(try finish(h, folder) == .alreadyFinished)
        #expect(h.encoder.calls.count == 2)
    }

    @Test func channelWithoutAudioDiscards() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 0)
        let outcome = try finish(h, folder)
        #expect(outcome == .discarded)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(h.encoder.calls.isEmpty)
    }

    @Test func aWAVWithoutAHeaderIsNoAudio() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, near: 1, far: 1)
        // Killed between creating the far file and writing its header.
        let handle = try FileHandle(forWritingTo: folder.fileURL("far_remote.wav"))
        try handle.truncate(atOffset: 10)
        try handle.close()
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.map(\.outcome) == [.discarded])
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
    }

    @Test func notAWAVIsKeptAsItIs() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 1)
        let foreign = Data(repeating: 7, count: 100)
        try foreign.write(to: folder.fileURL("far_remote.wav"))
        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.near: .encoded(frames: 16_000), .far: .keptWAV(.notARecording)]))
        #expect(try Data(contentsOf: folder.fileURL("far_remote.wav")) == foreign)
        let record = try h.record(at: folder)
        #expect(record.files == MeetingRecord.Files(farRemote: "far_remote.wav", nearMe: "near_me.flac"))
    }

    @Test func encodeFailureKeepsWAVs() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 1)
        h.encoder.set(mode: .fail)
        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.near: .keptWAV(.encodeFailed), .far: .keptWAV(.encodeFailed)]))
        #expect(names(folder) == ["far_remote.wav", "meeting.json", "near_me.wav"])
        let record = try h.record(at: folder)
        #expect(record.files == MeetingRecord.Files(farRemote: "far_remote.wav", nearMe: "near_me.wav",
                                                    monitorStereo: nil))
    }

    @Test func lengthMismatchKeepsWAV() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 2, far: 2)
        h.encoder.set(mode: .returnFrames(32_000 - 1_601))
        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.near: .keptWAV(.lengthMismatch), .far: .keptWAV(.lengthMismatch)]))
        #expect(names(folder) == ["far_remote.wav", "meeting.json", "near_me.wav"])

        let h2 = try MacRecorderHarness()
        defer { h2.cleanUp() }
        let folder2 = try stopped(h2, near: 2, far: 2)
        h2.encoder.set(mode: .returnFrames(32_000 - 1_600))
        let outcome2 = try finish(h2, folder2)
        #expect(outcome2 == .finished([.near: .encoded(frames: 32_000), .far: .encoded(frames: 32_000)]))
    }

    @Test func unreadableRecordIsLeftAlone() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try stopped(h, near: 1, far: 1)
        let junk = Data("{ not json".utf8)
        try junk.write(to: folder.fileURL("meeting.json"))
        let outcome = try finish(h, folder)
        #expect(outcome == .finished([.near: .encoded(frames: 16_000), .far: .encoded(frames: 16_000)]))
        #expect(try Data(contentsOf: folder.fileURL("meeting.json")) == junk)
        #expect(names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
    }

    @Test func recordMissingIsWritten() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let call = try stopped(h, near: 1, far: 1)
        try FileManager.default.removeItem(at: call.fileURL("meeting.json"))
        _ = try finish(h, call)
        let callRecord = try h.record(at: call)
        #expect(callRecord.mode == .call)
        #expect(callRecord.profile == "mac")
        #expect(callRecord.stopReason == "interrupted")
        #expect(callRecord.startedAtText == "2026-11-28T09:00:00+0000")
        #expect(callRecord.files == MeetingRecord.Files(farRemote: "far_remote.flac", nearMe: "near_me.flac"))

        let person = try stopped(h, near: 0, far: 1, mode: .inPerson)
        try FileManager.default.removeItem(at: person.fileURL("meeting.json"))
        _ = try finish(h, person)
        let personRecord = try h.record(at: person)
        #expect(personRecord.mode == .inPerson)
        #expect(personRecord.json["near_device"] == .null)
        #expect(personRecord.files == MeetingRecord.Files(farRemote: "far_remote.flac"))
    }

    @Test func recoverFinishesKilledRecording() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, near: 2.5, far: 2.5)
        // A write cut off in the middle of a sample, and the files' last write 40 s in.
        let handle = try FileHandle(forWritingTo: folder.fileURL("far_remote.wav"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([1, 2, 3]))
        try handle.close()
        let date = started.addingTimeInterval(40)
        for name in ["near_me.wav", "far_remote.wav"] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.fileURL(name).path)
        }
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc,
                                                   now: started.addingTimeInterval(9_999))
        #expect(results.count == 1)
        let result = try #require(results.first)
        #expect(result.destination == .context(.business))
        #expect(result.folderName == folder.name)
        #expect(result.outcome == .finished([.near: .encoded(frames: 40_000), .far: .encoded(frames: 40_001)]))
        #expect(result.wasCutShort)
        let record = try h.record(at: folder)
        #expect(record.endedAtText == "2026-11-28T09:00:40+0000")
        #expect(record.durationSeconds == 2)
        #expect(record.stopReason == "interrupted")
        #expect(names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
    }

    @Test func endedAtIsTheNewestWAVDate() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, near: 1, far: 1)
        let dates = ["near_me.wav": 30.0, "far_remote.wav": 40.0]
        for (name, offset) in dates {
            try FileManager.default.setAttributes([.modificationDate: started.addingTimeInterval(offset)],
                                                  ofItemAtPath: folder.fileURL(name).path)
        }
        _ = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc,
                                         now: started.addingTimeInterval(9_999))
        let record = try h.record(at: folder)
        #expect(record.endedAtText == "2026-11-28T09:00:40+0000")
    }

    @Test func endedAtFallsBackToNowWhenNoWAVRemains() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, near: 1, far: 1)
        let fm = FileManager.default
        try Data("fLaC".utf8).write(to: folder.fileURL("near_me.flac"))
        try Data("fLaC".utf8).write(to: folder.fileURL("far_remote.flac"))
        try fm.removeItem(at: folder.fileURL("near_me.wav"))
        try fm.removeItem(at: folder.fileURL("far_remote.wav"))
        _ = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc,
                                         now: started.addingTimeInterval(77))
        let record = try h.record(at: folder)
        #expect(record.endedAtText == "2026-11-28T09:01:17+0000")
    }

    enum Scenario: CaseIterable, CustomTestStringConvertible {
        case nearFLACAndWAVs, nearFLACOnlyFarWAV, bothFLACsAndMarker, staleTemporaries
        var testDescription: String { String(describing: self) }
    }

    @Test(arguments: Scenario.allCases)
    func recoverAfterKillDuringFinish(_ scenario: Scenario) throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try killed(h, near: 2, far: 2)
        let fm = FileManager.default
        let fake = Data("fLaC-earlier".utf8)
        switch scenario {
        case .nearFLACAndWAVs:
            try fake.write(to: folder.fileURL("near_me.flac"))
        case .nearFLACOnlyFarWAV:
            try fake.write(to: folder.fileURL("near_me.flac"))
            try fm.removeItem(at: folder.fileURL("near_me.wav"))
        case .bothFLACsAndMarker:
            try fake.write(to: folder.fileURL("near_me.flac"))
            try fake.write(to: folder.fileURL("far_remote.flac"))
            try fm.removeItem(at: folder.fileURL("near_me.wav"))
            try fm.removeItem(at: folder.fileURL("far_remote.wav"))
        case .staleTemporaries:
            try fake.write(to: folder.fileURL(MacRecordingFinisher.temporaryPrefix(.near) + "AAAA.flac"))
            try fake.write(to: folder.fileURL(MacRecordingFinisher.temporaryPrefix(.far) + "BBBB.flac"))
        }
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.count == 1)
        guard case .finished(let channels)? = results.first?.outcome else {
            Issue.record("the recording was not finished")
            return
        }
        switch scenario {
        case .nearFLACAndWAVs, .staleTemporaries:
            #expect(channels == [.near: .encoded(frames: 32_000), .far: .encoded(frames: 32_000)])
        case .nearFLACOnlyFarWAV:
            #expect(channels == [.near: .alreadyEncoded, .far: .encoded(frames: 32_000)])
        case .bothFLACsAndMarker:
            #expect(channels == [.near: .alreadyEncoded, .far: .alreadyEncoded])
        }
        #expect(names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
        let record = try h.record(at: folder)
        #expect(record.files == MeetingRecord.Files(farRemote: "far_remote.flac", nearMe: "near_me.flac"))
        #expect(record.endedAtText != nil)
    }

    @Test func recoverDiscardsWhatCannotBeKept() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        // A header-only far WAV with near audio.
        let headerOnly = try killed(h, near: 2, far: 0)
        #expect(FileManager.default.fileExists(atPath: headerOnly.fileURL("far_remote.wav").path))
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.map(\.outcome) == [.discarded])
        #expect(!FileManager.default.fileExists(atPath: headerOnly.url.path))
    }

    @Test func recoverDiscardsMarkerOnly() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let url = h.folderURL("2026-11-28_090000_empty")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathComponent(".earshot-recording"))
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.map(\.outcome) == [.discarded])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func recoverWalksOnlyStagingFolders() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let fm = FileManager.default
        // A finished staged folder.
        let finishedFolder = try stopped(h, near: 1, far: 1)
        _ = try finish(h, finishedFolder)
        let callsBefore = h.encoder.calls.count
        // A hidden folder holding a marker.
        let hidden = h.folderURL(".hidden-recording")
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data().write(to: hidden.appendingPathComponent(".earshot-recording"))
        try Data("x".utf8).write(to: hidden.appendingPathComponent("far_remote.wav"))
        // A marked folder directly in Recordings/, not under a destination folder.
        let stray = h.staging.url.appendingPathComponent("2026-11-28_090000_stray", isDirectory: true)
        try fm.createDirectory(at: stray, withIntermediateDirectories: true)
        try Data().write(to: stray.appendingPathComponent(".earshot-recording"))
        try Data("x".utf8).write(to: stray.appendingPathComponent("far_remote.wav"))

        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.isEmpty)
        #expect(h.encoder.calls.count == callsBefore)
        #expect(fm.fileExists(atPath: hidden.appendingPathComponent(".earshot-recording").path))
        #expect(fm.fileExists(atPath: stray.appendingPathComponent(".earshot-recording").path))
        #expect(try Data(contentsOf: hidden.appendingPathComponent("far_remote.wav")) == Data("x".utf8))
        #expect(try Data(contentsOf: stray.appendingPathComponent("far_remote.wav")) == Data("x".utf8))
        #expect(names(finishedFolder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
    }

    @Test func recoverIsInDestinationThenNameOrder() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let personal = try h.recorder.start(h.request(mode: .inPerson, title: "b", destination: .context(.personal)))
        h.push(seconds: 1, channel: .far)
        _ = h.recorder.stop()
        try Data().write(to: personal.fileURL(".earshot-recording"))
        h.clock.advance(by: 10)
        let first = try h.recorder.start(h.request(mode: .inPerson, title: "z", destination: .context(.business)))
        h.push(seconds: 1, channel: .far)
        _ = h.recorder.stop()
        try Data().write(to: first.fileURL(".earshot-recording"))
        let second = try h.recorder.start(h.request(mode: .inPerson, title: "a", destination: .context(.business)))
        h.push(seconds: 1, channel: .far)
        _ = h.recorder.stop()
        try Data().write(to: second.fileURL(".earshot-recording"))
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        // Business before personal, and by name inside a destination.
        #expect(second.name < first.name)
        #expect(results.map(\.folderName) == [second.name, first.name, personal.name])
        #expect(results.map(\.destination) == [.context(.business), .context(.business), .context(.personal)])
    }

    @Test func recoveredRecordingIsPending() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try killed(h, near: 2, far: 2)
        let results = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: utc, now: h.clock.now())
        #expect(results.count == 1)
        let report = RecordingDelivery.deliverAll(from: h.staging, to: MeetingsRoot(url: h.meetingsRoot))
        #expect(report.delivered.count == 1)
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.meetingsRoot)], timeZone: utc).scan()
        let list = LibraryPending.select(from: scan.entries, now: h.clock.now().addingTimeInterval(86_400),
                                         recording: [])
        #expect(list.meetings.count == 1)
        let meeting = try #require(list.meetings.first)
        #expect(meeting.mode == .call)
        #expect(meeting.audio.map(\.url.lastPathComponent).sorted() == ["far_remote.flac", "near_me.flac"])
    }
}
