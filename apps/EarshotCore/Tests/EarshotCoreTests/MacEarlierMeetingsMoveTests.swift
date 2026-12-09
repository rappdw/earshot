import Foundation
import Testing
import EarshotCore

struct MacEarlierMeetingsMoveTests {
    private let businessID = ContextLayoutIDs.business
    private let otherID = ContextLayoutIDs.other
    private let home = URL(fileURLWithPath: "/nonexistent-home", isDirectory: true)

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    /// Business has the chosen folder Work as its current folder; its earlier
    /// folders are the standard business/ and the chosen Archive.
    private struct World {
        let h: MacTranscriberHarness
        let work: URL
        let archive: URL
        let standard: URL
        let layout: MeetingsLayout
    }

    private func world() throws -> World {
        let h = try MacTranscriberHarness()
        let work = try h.chosenFolder("Work")
        let archive = try h.chosenFolder("Archive")
        let layout = h.layout(business: h.chosen(businessID, work), businessEarlier: [h.chosen(otherID, archive)])
        return World(h: h, work: work, archive: archive,
                     standard: h.root.appendingPathComponent("business", isDirectory: true), layout: layout)
    }

    private func name(_ number: Int) -> String { String(format: "2026-11-%02d_090000_m%d", number, number) }

    /// A finished call whose record already names `context` (so a move has nothing to write).
    @discardableResult
    private func meeting(_ w: World, _ name: String, in parent: URL, title: String? = "Weekly sync",
                         context: MeetingContext? = .business) throws -> MeetingFolder {
        let folder = try w.h.namedCall(name, in: parent, title: title)
        if var record = try folder.readRecord() {
            record.setContext(context)
            try folder.writeRecord(record)
        }
        return folder
    }

    private func plan(_ w: World, context: MeetingContext = .business) throws -> EarlierMeetingsPlan {
        try EarlierMeetingsPlan.make(layout: w.layout, context: context, timeZone: MacTranscriberHarness.utc, home: home)
    }

    private func names(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: One rename each

    @Test func eachMeetingIsOneRename() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...3 { try meeting(w, name(number), in: w.standard) }
        try meeting(w, name(4), in: w.archive)
        let script = RenameScript()
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: script)
        let report = await mover.run(try plan(w))
        #expect(report.movedCount == 4)
        #expect(script.calls.count == 4)
        let expected = (1...3).map { (w.standard.appendingPathComponent(name($0)).path, w.work.appendingPathComponent(name($0)).path) }
            + [(w.archive.appendingPathComponent(name(4)).path, w.work.appendingPathComponent(name(4)).path)]
        #expect(script.calls.map(\.from) == expected.map(\.0))
        #expect(script.calls.map(\.to) == expected.map(\.1))
        #expect(report.moved.map(\.newKey) == (1...3).map { "business@\(businessID)/\(name($0))" }
                + ["business@\(businessID)/\(name(4))"])
    }

    @Test func nothingIsCopiedOrDeleted() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...3 { try meeting(w, name(number), in: w.standard) }
        try meeting(w, name(4), in: w.archive)
        let before = EarlierMeetingsFixtures.contents(of: w.standard)
            .merging(EarlierMeetingsFixtures.contents(of: w.archive)) { $0 + $1 }
        #expect(before.count > 4)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(try plan(w))
        #expect(report.movedCount == 4)
        // The same files with the same bytes, now under Work, and nothing left behind.
        #expect(EarlierMeetingsFixtures.contents(of: w.work) == before)
        #expect(EarlierMeetingsFixtures.contents(of: w.standard).isEmpty)
        #expect(EarlierMeetingsFixtures.contents(of: w.archive).isEmpty)
    }

    @Test func recordIsNotRewrittenWhenContextIsRight() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let folder = try meeting(w, name(1), in: w.standard, context: .business)
        let before = try Data(contentsOf: folder.fileURL("meeting.json"))
        let writes = Counter()
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, writeRecord: { try $0.writeRecord($1); writes.bump() })
        let report = await mover.run(try plan(w))
        #expect(report.movedCount == 1)
        #expect(writes.value == 0)
        #expect(try Data(contentsOf: w.work.appendingPathComponent(name(1)).appendingPathComponent("meeting.json")) == before)
    }

    @Test func recordNamingAnotherContextIsRewritten() async throws {
        let w = try world(); defer { w.h.cleanup() }
        try meeting(w, name(1), in: w.standard, context: .personal)
        let writes = Counter()
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, writeRecord: { try $0.writeRecord($1); writes.bump() })
        let report = await mover.run(try plan(w))
        #expect(report.movedCount == 1)
        #expect(writes.value == 1)
        let moved = MeetingFolder(url: w.work.appendingPathComponent(name(1)))
        #expect(try moved.readRecord()?.context == .business)
    }

    @Test func refusalsFollowTheMoversOrder() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let recording = try meeting(w, name(1), in: w.standard)
        try Data().write(to: recording.fileURL(RecordingFinisher.markerFileName))
        try meeting(w, name(1), in: w.work)                       // the name is taken as well
        try meeting(w, name(2), in: w.standard)
        try meeting(w, name(2), in: w.work)                       // only nameTaken
        try meeting(w, name(3), in: w.standard)                   // free
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)

        let report = await mover.run(try plan(w))
        #expect(report.moved.map(\.oldKey) == ["business/" + name(3)])
        #expect(report.refused.map(\.key) == ["business/" + name(1), "business/" + name(2)])
        #expect(report.refused.map(\.error) == [.stillRecording, .nameTaken])
        #expect(report.refused.map(\.title) == ["Weekly sync", "Weekly sync"])
        #expect(names(w.standard) == [name(1), name(2)])
        #expect(report.message.hasPrefix("Moved 1 of 3 meetings to Work.\n"))
    }

    /// A call meeting in the standard business folder whose transcription is held in flight by `gate`.
    @Test func meetingBeingTranscribedIsRefusedAndStays() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let folder = try w.h.callMeeting(context: "business")
        try w.h.save(folder, slot: "call", key: try w.h.callKey(folder), phase: .waiting)
        let gate = GatedTransport()
        w.h.overrideTransport = gate
        let (mover, transcriber, _) = earlierRig(w.h, layout: w.layout)
        await transcriber.runPass()
        await gate.waitForRequest()
        let held = await mover.run(try plan(w))
        #expect(held.refused.map(\.error) == [.beingTranscribed])
        #expect(held.movedCount == 0)
        #expect(exists(folder.url))
        #expect(names(w.work).isEmpty)
        // Let the held job finish; then the meeting moves.
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await transcriber.waitForIdle()
        let after = await mover.run(try plan(w))
        #expect(after.movedCount == 1)
        #expect(!exists(folder.url))
        #expect(names(w.work) == [folder.name])
    }

    @Test func meetingBeingSummarizedIsRefusedAndStays() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let folder = try w.h.callMeeting(context: "business")
        try Data("# Transcript\n\n**[00:00:01] ROOM:** we agreed the budget\n".utf8)
            .write(to: folder.fileURL("transcript.md"))
        try w.h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let gate = GatedTransport()
        let (mover, _, summarizer) = earlierRig(w.h, layout: w.layout, summaryTransport: gate)
        await summarizer.runPass()
        await gate.waitForRequest()
        let held = await mover.run(try plan(w))
        #expect(held.refused.map(\.error) == [.beingSummarized])
        #expect(held.movedCount == 0)
        #expect(exists(folder.url))
        #expect(names(w.work).isEmpty)
        await summarizer.forget(folderName: "business/" + folder.name)
        let after = await mover.run(try plan(w))
        #expect(after.movedCount == 1)
        #expect(names(w.work) == [folder.name])
    }

    @Test func otherFailuresAreListedNotCounted() async throws {
        let w = try world(); defer { w.h.cleanup() }
        try meeting(w, name(1), in: w.standard)
        try meeting(w, name(2), in: w.standard)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: RenameScript([.fail(EIO)]))
        let report = await mover.run(try plan(w))
        #expect(report.refused.map(\.error) == [.couldNotMove])
        #expect(report.movedCount == 1)
        #expect(names(w.standard) == [name(1)])
    }

    @Test func jobStateFollowsTheMeeting() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let folder = try w.h.callMeeting(context: "business")
        let oldKey = w.h.id(folder)
        try w.h.save(folder, slot: "call", key: try w.h.callKey(folder), phase: .waiting)
        let (mover, transcriber, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(try plan(w))
        let newKey = "business@\(businessID)/\(folder.name)"
        #expect(report.moved.map(\.newKey) == [newKey])
        #expect(!exists(folder.url))

        let id = TestEnv.jobID
        let path = "/v1/jobs/\(id.rawValue)"
        w.h.transport.enqueue(CallScript.job(id, "done"))
        w.h.transport.enqueue(try CallScript.transcript(id))
        w.h.transport.enqueue(JobScript.deleted(id))
        await w.h.settle(transcriber)
        #expect(w.h.calls == ["GET " + path, "GET " + path + "/transcript", "DELETE " + path])
        #expect(exists(w.work.appendingPathComponent(folder.name).appendingPathComponent("transcript.json")))
        #expect(w.h.statuses(of: newKey).last == .done)
        #expect(w.h.statuses(of: oldKey).isEmpty)
    }

    // MARK: Progress and messages

    @Test func progressIsReportedAfterEachMeeting() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...2 { try meeting(w, name(number), in: w.standard) }
        try meeting(w, name(3), in: w.archive)
        try meeting(w, name(2), in: w.work)                       // refused: nameTaken
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let recorder = ProgressRecorder()
        let report = await mover.run(try plan(w), progress: { recorder.record($0, $1) })
        #expect(recorder.calls.map(\.done) == [1, 2, 3])
        #expect(recorder.calls.map(\.total) == [3, 3, 3])
        #expect(report.movedCount == 2)
        #expect(report.refused.count == 1)
    }

    @Test func messageListsEachRefusedMeeting() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let title = "Q3 \u{201C}plan\u{201D} \u{1F4C8}"
        try meeting(w, name(1), in: w.standard, title: title)
        try meeting(w, name(1), in: w.work)
        try meeting(w, name(2), in: w.standard)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(try plan(w))
        #expect(report.message == "Moved 1 of 2 meetings to Work.\n"
                + "\u{201C}\(title)\u{201D}: A folder with the same name is already there. Neither folder was changed.")
        #expect(report.total == 2)
        #expect(report.destinationName == "Work")
    }

    // MARK: Volumes

    @Test func otherVolumeFolderGivesOneLineAndNoRename() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...3 { try meeting(w, name(number), in: w.standard) }
        for number in 4...5 { try meeting(w, name(number), in: w.archive) }
        let script = RenameScript()
        let archive = w.archive
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: script, sameVolume: { folder, _ in
            folder.standardizedFileURL != archive.standardizedFileURL
        })
        let recorder = ProgressRecorder()
        let report = await mover.run(try plan(w), progress: { recorder.record($0, $1) })
        #expect(report.total == 5)
        #expect(report.movedCount == 3)
        #expect(report.refused.isEmpty)
        #expect(report.otherVolumeFolders == [w.archive.standardizedFileURL.path])
        #expect(script.calls.count == 3)
        #expect(script.calls.allSatisfy { $0.from.hasPrefix(w.standard.path) })
        #expect(names(w.archive) == [name(4), name(5)])
        #expect(recorder.calls.map(\.done) == [1, 2, 3, 5])
        let lines = report.message.split(separator: "\n").map(String.init)
        #expect(lines == ["Moved 3 of 5 meetings to Work.",
                          EarlierMeetingsText.otherVolumeLine(context: .business, displayPath: w.archive.standardizedFileURL.path)])
    }

    @Test func otherVolumeFolderFirstIsSkippedWithoutBlockingTheRest() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...2 { try meeting(w, name(number), in: w.standard) }
        try meeting(w, name(3), in: w.archive)
        let script = RenameScript()
        let standard = w.standard
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: script, sameVolume: { folder, _ in
            folder.standardizedFileURL != standard.standardizedFileURL
        })
        let recorder = ProgressRecorder()
        let report = await mover.run(try plan(w), progress: { recorder.record($0, $1) })
        #expect(recorder.calls.map(\.done) == [2, 3])
        #expect(report.movedCount == 1)
        #expect(script.calls.count == 1)
        #expect(names(w.standard) == [name(1), name(2)])
        #expect(names(w.work) == [name(3)])
    }

    @Test func exdevOnTheFirstMeetingMarksTheFolder() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...3 { try meeting(w, name(number), in: w.standard) }
        for number in 4...5 { try meeting(w, name(number), in: w.archive) }
        let script = RenameScript([.fail(EXDEV)])
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: script)   // the volume test says "same"
        let recorder = ProgressRecorder()
        let report = await mover.run(try plan(w), progress: { recorder.record($0, $1) })
        #expect(script.calls.count == 3)                         // one failed try, then the two in Archive
        #expect(script.calls[0].from == w.standard.appendingPathComponent(name(1)).path)
        #expect(script.calls.dropFirst().allSatisfy { $0.from.hasPrefix(w.archive.path) })
        #expect(report.otherVolumeFolders == [w.standard.standardizedFileURL.path])
        #expect(report.refused.isEmpty)
        #expect(report.movedCount == 2)
        #expect(names(w.standard) == (1...3).map(name))
        #expect(names(w.work) == [name(4), name(5)])
        #expect(recorder.calls.map(\.done) == [3, 4, 5])
        #expect(report.message.components(separatedBy: "\n").filter { $0.contains("another disk") }.count == 1)
    }

    @Test func sameVolumeIsTrueForSiblingsAndForUnreadablePaths() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let one = try h.chosenFolder("One")
        let two = try h.chosenFolder("Two")
        #expect(MacEarlierMeetingsMover.sameVolume(one, two))
        // A destination that does not exist is judged by its parent.
        #expect(MacEarlierMeetingsMover.sameVolume(one, two.appendingPathComponent("not-made-yet")))
        // Anything unreadable leaves the decision to the rename.
        let missing = h.dir.appendingPathComponent("Missing")
        #expect(MacEarlierMeetingsMover.sameVolume(missing, two))
        #expect(MacEarlierMeetingsMover.sameVolume(one, missing.appendingPathComponent("a/b")))
        // A folder on a different device compares false, where this machine has one.
        var here = stat()
        #expect(stat(h.dir.path, &here) == 0)
        for candidate in ["/proc", "/dev", "/sys", "/Volumes"] {
            var other = stat()
            if stat(candidate, &other) == 0, other.st_dev != here.st_dev {
                #expect(!MacEarlierMeetingsMover.sameVolume(URL(fileURLWithPath: candidate), two))
                #expect(!MacEarlierMeetingsMover.sameVolume(two, URL(fileURLWithPath: candidate)))
                break
            }
        }
    }

    // MARK: Again, empty folders, other contexts

    @Test func runningAgainTakesOnlyWhatIsLeft() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...3 { try meeting(w, name(number), in: w.standard) }
        let clash = try meeting(w, name(2), in: w.work)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let first = await mover.run(try plan(w))
        #expect(first.movedCount == 2)
        #expect(first.refused.map(\.key) == ["business/" + name(2)])
        try FileManager.default.removeItem(at: clash.url)
        let second = try plan(w)
        #expect(second.total == 1)
        let again = await mover.run(second)
        #expect(again.moved.map(\.oldKey) == ["business/" + name(2)])
        #expect(again.message == "Moved 1 of 1 meetings to Work.")
        #expect(names(w.work) == (1...3).map(name))
        #expect(try plan(w).total == 0)
        let nothing = await mover.run(try plan(w))
        #expect(nothing.message == "There are no meetings in earlier Business folders to move.")
    }

    @Test func emptiedEarlierFolderIsLeftInPlace() async throws {
        let w = try world(); defer { w.h.cleanup() }
        try meeting(w, name(1), in: w.archive)
        try meeting(w, name(2), in: w.standard)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(try plan(w))
        #expect(report.movedCount == 2)
        #expect(exists(w.archive))
        #expect(exists(w.standard))
        #expect(names(w.archive).isEmpty)
        #expect(names(w.standard).isEmpty)
    }

    @Test func otherContextAndTopLevelAreUntouched() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let personalWork = try w.h.chosenFolder("PersonalWork")
        let layout = w.h.layout(business: w.h.chosen(businessID, w.work),
                                businessEarlier: [w.h.chosen(otherID, w.archive)],
                                personal: w.h.chosen(ContextLayoutIDs.personal, personalWork))
        let personalStandard = w.h.root.appendingPathComponent("personal", isDirectory: true)
        try meeting(w, name(1), in: w.standard)
        try meeting(w, name(2), in: personalStandard, context: .personal)
        try meeting(w, name(3), in: w.h.root, context: nil)
        try meeting(w, name(4), in: personalWork, context: .personal)
        let (mover, _, _) = earlierRig(w.h, layout: layout)
        let made = try EarlierMeetingsPlan.make(layout: layout, context: .business,
                                                timeZone: MacTranscriberHarness.utc, home: home)
        #expect(made.keys == ["business/" + name(1)])
        let report = await mover.run(made)
        #expect(report.movedCount == 1)
        #expect(names(personalStandard) == [name(2)])
        #expect(names(personalWork) == [name(4)])
        #expect(exists(w.h.root.appendingPathComponent(name(3))))
        #expect(names(w.work) == [name(1)])
    }

    @Test func sameNameInTwoEarlierFoldersMovesTheFirst() async throws {
        let w = try world(); defer { w.h.cleanup() }
        try meeting(w, name(1), in: w.standard, title: "From standard")
        try meeting(w, name(1), in: w.archive, title: "From archive")
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(try plan(w))
        #expect(report.moved.map(\.oldKey) == ["business/" + name(1)])
        #expect(report.refused.map(\.key) == ["business@\(otherID)/" + name(1)])
        #expect(report.refused.map(\.error) == [.nameTaken])
        #expect(report.refused.map(\.title) == ["From archive"])
        #expect(names(w.archive) == [name(1)])
        #expect(try MeetingFolder(url: w.work.appendingPathComponent(name(1))).readRecord()?.title == "From standard")
    }

    // MARK: Whole refusals

    @Test func destinationUnavailableRefusesTheWhole() async throws {
        let w = try world(); defer { w.h.cleanup() }
        let layout = w.h.layout(business: w.h.chosen(businessID, nil, path: "~/Drive/Meetings"))
        try meeting(w, name(1), in: w.standard)
        let script = RenameScript()
        let (mover, _, _) = earlierRig(w.h, layout: layout, script: script)
        let made = try EarlierMeetingsPlan.make(layout: layout, context: .business,
                                                timeZone: MacTranscriberHarness.utc, home: home)
        #expect(made.total == 1)
        let report = await mover.run(made)
        #expect(script.calls.isEmpty)
        #expect(report.refusedWhole == .destinationUnavailable)
        #expect(report.message == MacMeetingMoveError.destinationUnavailable.message)
        #expect(names(w.standard) == [name(1)])
    }

    @Test func importAtStartRefusesTheWhole() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...2 { try meeting(w, name(number), in: w.standard) }
        let script = RenameScript()
        let (mover, _, _) = earlierRig(w.h, layout: w.layout, script: script)
        let importing = ImportingSwitch.always
        let report = await mover.run(try plan(w), isImporting: { importing.ask() })
        #expect(script.calls.isEmpty)
        #expect(report.refusedWhole == .beingImported)
        #expect(report.message == MacMeetingMoveError.beingImported.message)
        #expect(names(w.standard) == [name(1), name(2)])
    }

    // MARK: Between meetings

    /// Every name is in exactly one of the two folders, and the first `moved` are in Work.
    private func expectEachInOnePlace(_ w: World, count: Int, moved: Int) {
        let work = names(w.work)
        let standard = names(w.standard)
        #expect(work.count == moved)
        #expect(Set(work).union(standard) == Set((1...count).map(name)))
        #expect(Set(work).isDisjoint(with: standard))
        #expect(work.count + standard.count == count)
    }

    @Test func importMidwayStopsBetweenMeetings() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...5 { try meeting(w, name(number), in: w.standard) }
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        // Asked at the start, before the second and before the third: the third answer is yes.
        let importing = ImportingSwitch.after(3)
        let recorder = ProgressRecorder()
        let report = await mover.run(try plan(w), isImporting: { importing.ask() }, progress: { recorder.record($0, $1) })
        #expect(report.stop == .importing)
        #expect(report.movedCount == 2)
        #expect(report.refused.isEmpty)
        #expect(importing.questions == 3)
        #expect(names(w.work) == [name(1), name(2)])
        #expect(names(w.standard) == [name(3), name(4), name(5)])
        expectEachInOnePlace(w, count: 5, moved: 2)
        #expect(recorder.calls.count == 2)
        #expect(report.message.hasSuffix(EarlierMeetingsText.stoppedForImport))
        #expect(report.message.hasPrefix("Moved 2 of 5 meetings to Work."))
    }

    @Test func cancelledRunStopsBetweenMeetings() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...4 { try meeting(w, name(number), in: w.standard) }
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let made = try plan(w)
        let task = Task {
            await mover.run(made, progress: { done, _ in
                if done == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        let report = await task.value
        #expect(report.stop == .cancelled)
        #expect(report.movedCount == 1)
        #expect(names(w.work) == [name(1)])
        #expect(names(w.standard) == [name(2), name(3), name(4)])
        expectEachInOnePlace(w, count: 4, moved: 1)
        #expect(report.message == "Moved 1 of 4 meetings to Work.\nThe rest were not moved.")
    }

    @Test func aRunAfterAnInterruptedOneFinishesIt() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for number in 1...4 { try meeting(w, name(number), in: w.standard) }
        // As if an earlier run was cut after its first rename.
        try FileManager.default.moveItem(at: w.standard.appendingPathComponent(name(1)),
                                         to: w.work.appendingPathComponent(name(1)))
        let made = try plan(w)
        #expect(made.keys == (2...4).map { "business/" + name($0) })
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let report = await mover.run(made)
        #expect(report.message == "Moved 3 of 3 meetings to Work.")
        #expect(names(w.work) == (1...4).map(name))
        #expect(names(w.standard).isEmpty)
    }

    @Test func movesThreeHundredMeetings() async throws {
        let w = try world(); defer { w.h.cleanup() }
        for index in 0..<300 {
            let parent = index < 150 ? w.standard : w.archive
            try EarlierMeetingsFixtures.lightMeeting(String(format: "2026-11-20_%06d_m", index), in: parent)
        }
        let made = try plan(w)
        #expect(made.total == 300)
        let (mover, _, _) = earlierRig(w.h, layout: w.layout)
        let recorder = ProgressRecorder()
        let report = await mover.run(made, progress: { recorder.record($0, $1) })
        #expect(report.movedCount == 300)
        #expect(report.total == 300)
        #expect(report.refused.isEmpty)
        #expect(recorder.calls.count == 300)
        #expect(recorder.calls.map(\.done) == Array(1...300))
        #expect(names(w.work).count == 300)
        #expect(names(w.standard).isEmpty)
        #expect(names(w.archive).isEmpty)
    }
}
