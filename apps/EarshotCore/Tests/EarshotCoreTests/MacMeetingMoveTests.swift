import Foundation
import Testing
import EarshotCore

struct MacMeetingMoveTests {
    private struct Rig {
        let transcriber: MacTranscriber
        let summarizer: PhoneSummarizer
        let mover: MacMeetingMover
    }

    private func rig(_ h: MacTranscriberHarness, script: RenameScript? = nil,
                     writeRecord: (@Sendable (MeetingFolder, MeetingRecord) throws -> Void)? = nil) -> Rig {
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        var rename: (@Sendable (String, String) -> Int32)?
        if let script { rename = { script.run($0, $1) } }
        return Rig(transcriber: transcriber, summarizer: summarizer,
                   mover: h.macMover(transcriber: transcriber, summarizer: summarizer, renameItem: rename,
                                     writeRecord: writeRecord))
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func contents(_ folder: MeetingFolder) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.url.path) {
            out[name] = try Data(contentsOf: folder.fileURL(name))
        }
        return out
    }

    private func record(_ folder: MeetingFolder) throws -> MeetingRecord {
        try #require(try folder.readRecord())
    }

    /// Dates a file older than the fake clock, so nothing looks like a live recording.
    private func age(_ folder: MeetingFolder, _ names: [String], to date: Date) throws {
        for name in names {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.fileURL(name).path)
        }
    }

    private func mtime(_ folder: MeetingFolder, _ name: String) throws -> Date {
        let attrs = try FileManager.default.attributesOfItem(atPath: folder.fileURL(name).path)
        return try #require(attrs[.modificationDate] as? Date)
    }

    // MARK: What moves

    @Test func moveRootToBusinessKeepsEveryFile() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: nil)
        let extras: [String: String] = [
            "notes.md": "## Summary\n- Budget\n", ".earmark.json": #"{"jobs": {}}"#,
            ".earmark-summary.json": #"{"k": 1}"#, ".earshot-ignore": "", "extra.bin": "unknown bytes",
        ]
        for (name, text) in extras { try Data(text.utf8).write(to: folder.fileURL(name)) }
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try age(folder, ["near_me.flac", "far_remote.flac"], to: old)
        let before = try contents(folder)
        let key = h.id(folder)
        let r = rig(h)
        let moved = try await r.mover.move(key: key, to: .context(.business))
        #expect(moved == MacMeetingMoved(oldKey: key, newKey: "business/" + folder.name, recordUpdated: true))
        #expect(!exists(folder.url))
        let there = try #require(h.folder(moved.newKey))
        var after = try contents(there)
        var expected = before
        // meeting.json is the one file that changes: only its context.
        let movedData = after.removeValue(forKey: "meeting.json")
        let originalData = expected.removeValue(forKey: "meeting.json")
        let movedJSON = try #require(movedData)
        let originalJSON = try #require(originalData)
        let movedRecord = try MeetingRecord(data: movedJSON)
        var original = try MeetingRecord(data: originalJSON)
        original.setContext(.business)
        #expect(movedRecord == original)
        #expect(after == expected)
        #expect(try mtime(there, "near_me.flac") == old)
        #expect(try mtime(there, "far_remote.flac") == old)
    }

    @Test func moveBusinessToPersonal() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        var rec = try record(folder)
        rec.setContext(.business)
        try folder.writeRecord(rec)
        let r = rig(h)
        let moved = try await r.mover.move(key: h.id(folder), to: .context(.personal))
        #expect(moved.newKey == "personal/" + folder.name)
        let there = try #require(h.folder(moved.newKey))
        #expect(try record(there).context == .personal)
        #expect(!exists(folder.url))
    }

    @Test func moveSetsContextField() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let keys = try record(folder).json.keys
        let r = rig(h)
        let moved = try await r.mover.move(key: folder.name, to: .context(.business))
        let rec = try record(try #require(h.folder(moved.newKey)))
        #expect(rec.context == .business)
        #expect(rec.json.keys == keys + ["context"])
    }

    @Test func moveToOtherRemovesContext() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "personal")
        var rec = try record(folder)
        rec.setContext(.personal)
        try folder.writeRecord(rec)
        let r = rig(h)
        let moved = try await r.mover.move(key: h.id(folder), to: .meetingsFolder)
        #expect(moved.newKey == folder.name)
        let there = try #require(h.folder(folder.name))
        #expect(there.url.deletingLastPathComponent().standardizedFileURL.path == h.root.standardizedFileURL.path)
        #expect(try record(there).json["context"] == nil)
    }

    @Test func createsMissingContextFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        try FileManager.default.removeItem(at: h.root.appendingPathComponent("personal"))
        let r = rig(h)
        let moved = try await r.mover.move(key: folder.name, to: .context(.personal))
        #expect(h.folder(moved.newKey) != nil)
    }

    @Test func missingRecordIsNotCreated() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
        try age(folder, ["near_me.flac", "far_remote.flac"], to: Date(timeIntervalSince1970: 1_700_000_000))
        let r = rig(h)
        let moved = try await r.mover.move(key: folder.name, to: .context(.business))
        #expect(moved.recordUpdated)
        let there = try #require(h.folder(moved.newKey))
        #expect(!exists(there.fileURL("meeting.json")))
    }

    @Test func unreadableRecordIsLeftAsIs() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let junk = Data("{not json at all".utf8)
        try junk.write(to: folder.fileURL("meeting.json"))
        let r = rig(h)
        let moved = try await r.mover.move(key: folder.name, to: .context(.business))
        #expect(moved.recordUpdated)
        let there = try #require(h.folder(moved.newKey))
        #expect(try Data(contentsOf: there.fileURL("meeting.json")) == junk)
    }

    @Test func recordAlreadyRightIsNotRewritten() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        var rec = try record(folder)
        rec.setContext(.business)
        try folder.writeRecord(rec)
        let path = folder.fileURL("meeting.json").path
        let before = try #require(try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int)
        let r = rig(h)
        let moved = try await r.mover.move(key: folder.name, to: .context(.business))
        let there = try #require(h.folder(moved.newKey))
        let after = try #require(try FileManager.default.attributesOfItem(atPath: there.fileURL("meeting.json").path)[.systemFileNumber] as? Int)
        #expect(after == before)
    }

    // MARK: Refusals

    @Test func refusedWhileUnfinished() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let r = rig(h)
        #expect(r.mover.refusal(key: folder.name, to: .context(.business)) == .stillRecording)
        await #expect(throws: MacMeetingMoveError.stillRecording) {
            try await r.mover.move(key: folder.name, to: .context(.business))
        }
        #expect(exists(folder.url))
    }

    @Test func refusedWhileCLIRecording() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let r = rig(h)
        await #expect(throws: MacMeetingMoveError.stillRecording) {
            try await r.mover.move(key: folder.name, to: .context(.personal))
        }
        #expect(exists(folder.url))
    }

    @Test func refusedWhileDelivering() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\n" + folder.name)
        let r = rig(h)
        await #expect(throws: MacMeetingMoveError.beingDelivered) {
            try await r.mover.move(key: h.id(folder), to: .context(.personal))
        }
        #expect(exists(folder.url))
    }

    @Test func allowedWhenMarkerNamesAnotherFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\nsome-other-folder")
        let r = rig(h)
        _ = try await r.mover.move(key: h.id(folder), to: .context(.personal))
        #expect(!exists(folder.url))
    }

    @Test func notFoundAndAlreadyThere() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        let r = rig(h)
        for key in ["2026-01-01_000000_none", "business/none", "../x", ""] {
            #expect(r.mover.refusal(key: key, to: .meetingsFolder) == .notFound)
            await #expect(throws: MacMeetingMoveError.notFound) { try await r.mover.move(key: key, to: .meetingsFolder) }
        }
        #expect(r.mover.refusal(key: h.id(folder), to: .context(.business)) == .alreadyThere)
        await #expect(throws: MacMeetingMoveError.alreadyThere) {
            try await r.mover.move(key: h.id(folder), to: .context(.business))
        }
        #expect(exists(folder.url))
    }

    @Test func collisionLeavesBoth() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let fm = FileManager.default
        let r = rig(h)
        for kind in ["folder", "file", "empty", "dangling"] {
            let folder = try h.callMeeting(context: nil, title: kind)
            let target = h.root.appendingPathComponent("business").appendingPathComponent(folder.name)
            switch kind {
            case "folder":
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                try Data("keep".utf8).write(to: target.appendingPathComponent("x"))
            case "file": try Data("keep".utf8).write(to: target)
            case "empty": try fm.createDirectory(at: target, withIntermediateDirectories: false)
            default: try fm.createSymbolicLink(atPath: target.path, withDestinationPath: "/nonexistent/\(folder.name)")
            }
            let source = try contents(folder)
            #expect(r.mover.refusal(key: folder.name, to: .context(.business)) == .nameTaken)
            await #expect(throws: MacMeetingMoveError.nameTaken) {
                try await r.mover.move(key: folder.name, to: .context(.business))
            }
            #expect(try contents(folder) == source)
            #expect((try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil || fm.fileExists(atPath: target.path))
            if kind == "folder" { #expect(try Data(contentsOf: target.appendingPathComponent("x")) == Data("keep".utf8)) }
            if kind == "empty" { #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty) }
        }
    }

    @Test func reservedNameToOther() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        for context in ["business", "personal"] {
            let parent = h.root.appendingPathComponent(context)
            try LibraryFixtures.meeting(
                context, in: parent,
                record: LibraryFixtures.record(title: "T", startedAt: "2026-11-20T14:00:00Z",
                                               endedAt: "2026-11-20T15:00:00Z", durationSec: 60),
                files: ["far_remote.flac": Data(repeating: 1, count: 100)])
        }
        let r = rig(h)
        for context in ["business", "personal"] {
            let key = context + "/" + context
            #expect(r.mover.refusal(key: key, to: .meetingsFolder) == .reservedName)
            await #expect(throws: MacMeetingMoveError.reservedName) { try await r.mover.move(key: key, to: .meetingsFolder) }
        }
        // Between contexts it is fine.
        let moved = try await r.mover.move(key: "business/business", to: .context(.personal)).newKey
        #expect(moved == "personal/business")
    }

    @Test func refusalWritesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let unfinished = try h.callMeeting(context: nil, title: "u")
        try Data().write(to: unfinished.fileURL(RecordingFinisher.markerFileName))
        let taken = try h.callMeeting(context: nil, title: "t")
        try FileManager.default.createDirectory(
            at: h.root.appendingPathComponent("business").appendingPathComponent(taken.name),
            withIntermediateDirectories: false)
        let there = try h.callMeeting(context: "personal", title: "p")
        let fine = try h.callMeeting(context: nil, title: "f")
        let r = rig(h)
        let before = h.tree()
        let results = [
            r.mover.refusal(key: "nothing", to: .meetingsFolder),
            r.mover.refusal(key: h.id(there), to: .context(.personal)),
            r.mover.refusal(key: unfinished.name, to: .context(.business)),
            r.mover.refusal(key: taken.name, to: .context(.business)),
            r.mover.refusal(key: fine.name, to: .context(.business)),
        ]
        #expect(results == [.notFound, .alreadyThere, .stillRecording, .nameTaken, nil])
        #expect(h.tree() == before)
    }

    @Test func sourceGoneIsNotFound() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let r = rig(h, script: RenameScript([.removeSourceFirst]))
        await #expect(throws: MacMeetingMoveError.notFound) {
            try await r.mover.move(key: folder.name, to: .context(.business))
        }
        #expect(!exists(h.root.appendingPathComponent("business").appendingPathComponent(folder.name)))
    }

    // MARK: Several

    @Test func severalMoveInOrder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = try h.callMeeting(context: nil, title: "A")
        let b = try h.callMeeting(context: "business", title: "B")
        let c = try h.callMeeting(context: nil, title: "C")
        let script = RenameScript()
        let r = rig(h, script: script)
        let report = await r.mover.move(keys: [c.name, h.id(b), a.name], to: .context(.personal))
        #expect(report.moved.map(\.newKey) == ["personal/" + c.name, "personal/" + b.name, "personal/" + a.name])
        #expect(report.moved.map(\.oldKey) == [c.name, "business/" + b.name, a.name])
        #expect(report.refused.isEmpty && report.unchanged.isEmpty)
        #expect(report.message == nil)
        #expect(script.calls.map(\.from).map { URL(fileURLWithPath: $0).lastPathComponent } == [c.name, b.name, a.name])
    }

    @Test func partialMoveReports() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = try h.callMeeting(context: nil, title: "First")
        let b = try h.callMeeting(context: nil, title: "Middle")
        let c = try h.callMeeting(context: nil, title: "Last")
        try FileManager.default.createDirectory(
            at: h.root.appendingPathComponent("business").appendingPathComponent(b.name),
            withIntermediateDirectories: false)
        let r = rig(h)
        let report = await r.mover.move(keys: [a.name, b.name, c.name], to: .context(.business))
        #expect(report.moved.count == 2)
        #expect(report.refused == [MacMeetingMoveRefusal(key: b.name, title: "Middle", error: .nameTaken)])
        #expect(report.message == "Moved 2 of 3 meetings to Business.\n\u{201C}Middle\u{201D}: "
                + MacMeetingMoveError.nameTaken.message)
        #expect(exists(b.url))
    }

    @Test func alreadyThereCountsAsUnchanged() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = try h.callMeeting(context: "business", title: "A")
        let b = try h.callMeeting(context: nil, title: "B")
        let r = rig(h)
        let report = await r.mover.move(keys: [h.id(a), b.name], to: .context(.business))
        #expect(report.unchanged == [h.id(a)])
        #expect(report.moved.map(\.oldKey) == [b.name])
        #expect(report.refused.isEmpty)
        #expect(report.message == nil)
        #expect(report.total == 2)
    }

    @Test func singleRefusalMessageIsTheReason() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let r = rig(h)
        let report = await r.mover.move(keys: ["nothing"], to: .context(.business))
        #expect(report.message == MacMeetingMoveError.notFound.message)
        #expect(report.refused.first?.title == "nothing")
    }

    @Test func titleFallsBackToFolderName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = try h.callMeeting(context: nil, title: nil)
        try FileManager.default.removeItem(at: a.fileURL("meeting.json"))
        try age(a, ["near_me.flac", "far_remote.flac"], to: Date(timeIntervalSince1970: 1_700_000_000))
        let b = try h.callMeeting(context: nil, title: "B")
        try FileManager.default.createDirectory(
            at: h.root.appendingPathComponent("business").appendingPathComponent(a.name),
            withIntermediateDirectories: false)
        let r = rig(h)
        let report = await r.mover.move(keys: [a.name, b.name], to: .context(.business))
        #expect(report.refused.first?.title == a.name)
    }

    @Test func duplicateKeysHandledOnce() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = try h.callMeeting(context: nil)
        let script = RenameScript()
        let r = rig(h, script: script)
        let report = await r.mover.move(keys: [a.name, a.name, a.name], to: .context(.business))
        #expect(report.moved.count == 1)
        #expect(report.refused.isEmpty && report.unchanged.isEmpty)
        #expect(script.calls.count == 1)
    }

    // MARK: Crash safety

    @Test func renameIsTheOnlyMove() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let before = h.tree()
        let script = RenameScript()
        let r = rig(h, script: script)
        let moved = try await r.mover.move(key: folder.name, to: .context(.business))
        #expect(script.calls.count == 1)
        #expect(script.calls[0].from == folder.url.path)
        #expect(script.calls[0].to == h.root.appendingPathComponent("business").appendingPathComponent(folder.name).path)
        // Only the one folder changed place; no copy, no leftover temporary file.
        let after = h.tree()
        let renamed = before.map { $0 == folder.name || $0.hasPrefix(folder.name + "/")
            ? "business/" + $0 : $0 }.sorted()
        #expect(after == renamed)
        #expect(h.folder(moved.newKey) != nil)
    }

    @Test func otherVolumeRefused() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let before = h.tree()
        let r = rig(h, script: RenameScript([.fail(EXDEV)]))
        await #expect(throws: MacMeetingMoveError.otherVolume) {
            try await r.mover.move(key: folder.name, to: .context(.business))
        }
        #expect(h.tree() == before)
    }

    @Test func otherRenameErrorsMapToRefusals() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let cases: [(Int32, MacMeetingMoveError)] = [
            (EEXIST, .nameTaken), (ENOTEMPTY, .nameTaken), (ENOTDIR, .nameTaken), (ENOENT, .notFound),
            (EACCES, .couldNotMove), (EIO, .couldNotMove)]
        for (code, expected) in cases {
            let folder = try h.callMeeting(context: nil, title: "x\(code)")
            let r = rig(h, script: RenameScript([.fail(code)]))
            await #expect(throws: expected) { try await r.mover.move(key: folder.name, to: .context(.business)) }
            #expect(exists(folder.url))
        }
    }

    private struct WriteFailed: Error {}

    @Test func recordWriteFailureRollsBack() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let before = try contents(folder)
        let script = RenameScript()
        let r = rig(h, script: script, writeRecord: { _, _ in throw WriteFailed() })
        await #expect(throws: MacMeetingMoveError.couldNotMove) {
            try await r.mover.move(key: folder.name, to: .context(.business))
        }
        #expect(script.calls.count == 2)
        #expect(script.calls[1].from == script.calls[0].to && script.calls[1].to == script.calls[0].from)
        #expect(try contents(folder) == before)
        #expect(!exists(h.root.appendingPathComponent("business").appendingPathComponent(folder.name)))
    }

    @Test func rollBackFailureReportsWarning() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil, title: "Alex sync")
        let r = rig(h, script: RenameScript([.real, .fail(EIO)]), writeRecord: { _, _ in throw WriteFailed() })
        let report = await r.mover.move(keys: [folder.name], to: .context(.business))
        #expect(report.moved == [MacMeetingMoved(oldKey: folder.name, newKey: "business/" + folder.name,
                                                 recordUpdated: false)])
        #expect(report.message == "\u{201C}Alex sync\u{201D}: moved, but its meeting.json still names the old context.")
        #expect(h.folder("business/" + folder.name) != nil)
        #expect(h.folder(folder.name) == nil)
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ text: String) { lock.withLock { items.append(text) } }
        var all: [String] { lock.withLock { items } }
    }

    @Test func stateBetweenRenameAndWrite() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        let source = folder.url.path
        let target = h.root.appendingPathComponent("business").appendingPathComponent(folder.name).path
        let seen = Seen()
        let r = rig(h, script: RenameScript([.real, .fail(EIO)]), writeRecord: { _, _ in
            let fm = FileManager.default
            seen.add("target=\(fm.fileExists(atPath: target)) source=\(fm.fileExists(atPath: source))")
            throw WriteFailed()
        })
        _ = try await r.mover.move(key: folder.name, to: .context(.business))
        #expect(seen.all == ["target=true source=false"])
        #expect(FileManager.default.fileExists(atPath: target))
        #expect(!FileManager.default.fileExists(atPath: source))
    }
}
