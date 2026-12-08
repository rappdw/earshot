import Foundation
import Testing
import EarshotCore

/// Every Mac action that finds a meeting by key, on a layout with a folder the
/// user chose. The standard business/ folder is an earlier folder there.
private enum Scene {
    static let businessID = ContextLayoutIDs.business
    static let name = "2026-11-28_090000_weekly-sync"

    /// Business has a chosen current folder `Work`; the standard folder is earlier.
    static func layout(_ h: MacTranscriberHarness) throws -> (layout: MeetingsLayout, work: URL) {
        let work = try h.chosenFolder("Work")
        return (h.layout(business: h.chosen(businessID, work)), work)
    }

    static var standardKey: String { "business/\(name)" }
    static var chosenKey: String { "business@\(businessID)/\(name)" }
}

struct MacMeetingDetailLayoutTests {
    @Test func loadsAMeetingInAnEarlierFolder() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, _) = try Scene.layout(h)
        let folder = try h.namedCall(Scene.name, in: h.root.appendingPathComponent("business"), title: "Old sync")
        try Data("# Transcript\n\n**[00:00:01] A:** old words\n".utf8).write(to: folder.fileURL("transcript.md"))
        try Data("## Summary\n- agreed\n".utf8).write(to: folder.fileURL("notes.md"))
        let detail = try #require(MacMeetingDetail.load(key: Scene.standardKey, layout: layout, timeZone: MacTranscriberHarness.utc))
        #expect(detail.key == Scene.standardKey)
        #expect(detail.title == "Old sync")
        #expect(detail.context == .business)
        #expect(detail.transcript.displayText.contains("old words"))
        #expect(detail.notes.displayText.contains("agreed"))
        #expect(detail.folderURL.standardizedFileURL == folder.url.standardizedFileURL)
        #expect(detail.playbackFiles.map(\.lastPathComponent).sorted() == ["far_remote.flac", "near_me.flac"])
        #expect(detail.recordingPointer.contains(Scene.name))
        // The root form on the same files gives the same detail.
        let standard = try #require(MacMeetingDetail.load(key: Scene.standardKey, root: h.root, timeZone: MacTranscriberHarness.utc))
        #expect(standard.title == detail.title && standard.playbackFiles == detail.playbackFiles)
    }

    @Test func loadsAMeetingInTheChosenFolderAndNotUnderTheWrongKey() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        try h.namedCall(Scene.name, in: work, title: "New sync")
        let detail = try #require(MacMeetingDetail.load(key: Scene.chosenKey, layout: layout, timeZone: MacTranscriberHarness.utc))
        #expect(detail.title == "New sync")
        #expect(detail.context == .business)
        #expect(MacMeetingDetail.load(key: Scene.standardKey, layout: layout, timeZone: MacTranscriberHarness.utc) == nil)
        #expect(MacMeetingDetail.load(key: Scene.chosenKey, root: h.root, timeZone: MacTranscriberHarness.utc) == nil)
        let gone = h.layout(business: h.chosen(Scene.businessID, nil))
        #expect(MacMeetingDetail.load(key: Scene.chosenKey, layout: gone, timeZone: MacTranscriberHarness.utc) == nil)
    }
}

struct MeetingSearchRowsLayoutTests {
    @Test func searchFindsMeetingsInChosenFolders() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let current = try h.namedCall("2026-11-28_100000_a", in: work)
        let earlier = try h.namedCall("2026-11-28_110000_b", in: h.root.appendingPathComponent("business"))
        let top = try h.namedCall("2026-11-28_120000_c", in: h.root)
        for folder in [current, earlier, top] {
            try Data("## Summary\n- the zebra budget\n".utf8).write(to: folder.fileURL("notes.md"))
        }
        let results = try MeetingSearchRows.search("zebra", layout: layout, timeZone: MacTranscriberHarness.utc,
                                                   isCancelled: { false })
        let rows = MeetingSearchRows.rows(from: results)
        #expect(Set(rows.map(\.key)) == ["business@\(Scene.businessID)/2026-11-28_100000_a", "business/2026-11-28_110000_b",
                                         "2026-11-28_120000_c"])
        #expect(rows.first { $0.key.hasPrefix("business@") }?.context == .business)
        // The root form sees only the standard locations.
        let old = try MeetingSearchRows.search("zebra", root: h.root, timeZone: MacTranscriberHarness.utc, isCancelled: { false })
        #expect(Set(MeetingSearchRows.rows(from: old).map(\.key)) == ["business/2026-11-28_110000_b", "2026-11-28_120000_c"])
    }
}

struct MacPendingLayoutTests {
    private func actions(_ h: MacTranscriberHarness, _ layout: MeetingsLayout, _ transcriber: MacTranscriber) -> MacPendingActions {
        MacPendingActions(layout: layout, staging: h.macStaging, timeZone: MacTranscriberHarness.utc,
                          clock: h.clock, transcriber: transcriber)
    }

    @Test func pendingListsAndTranscribesAnEarlierFolderMeeting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, _) = try Scene.layout(h)
        let folder = try h.cliWavInPerson()
        let key = "business/\(folder.name)"
        h.layoutOverride = layout
        let scan = try MeetingLibrary(layout: layout, timeZone: MacTranscriberHarness.utc).scan()
        let list = MacPendingList.make(from: scan, now: h.clock.now(), includeIgnored: false)
        #expect(list.rows.map(\.id) == [key])
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, layout, transcriber)
        #expect(a.transcribeRefusal(key: key) == nil)
        h.scriptSingleDone()
        try await a.transcribe(key: key)
        await transcriber.waitForIdle()
        #expect(Array(h.calls.prefix(1)) == ["POST /v1/transcriptions"])
        #expect(try folder.readTranscript() != nil)
        #expect(h.statuses(of: key).last == .done)
    }

    @Test func ignoreAndStopIgnoringWorkInAChosenFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let folder = try h.namedCall("2026-11-28_100000_a", in: work)
        let key = "business@\(Scene.businessID)/2026-11-28_100000_a"
        let a = actions(h, layout, h.transcriber())
        try await a.ignore(key: key)
        #expect(FileManager.default.fileExists(atPath: folder.fileURL(MeetingFolder.ignoreMarkerFileName).path))
        try a.stopIgnoring(key: key)
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL(MeetingFolder.ignoreMarkerFileName).path))
        // The key of another location is not found.
        #expect(a.transcribeRefusal(key: "business/2026-11-28_100000_a") == .notFound)
    }

    @Test func aMeetingBeingDeliveredToAChosenFolderIsRefused() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let folder = try h.cliWavInPerson()
        try FileManager.default.moveItem(at: folder.url, to: work.appendingPathComponent(folder.name))
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business), name: "2026-11-28_090000_src",
                                               marker: "business\n\(folder.name)\nbusiness@\(Scene.businessID)")
        let a = actions(h, layout, h.transcriber())
        #expect(a.transcribeRefusal(key: "business@\(Scene.businessID)/\(folder.name)") == .beingDelivered)
    }
}

struct MacTranscriberLayoutTests {
    @Test func passTranscribesAMacRecordingInAChosenFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let folder = try h.namedCall("2026-11-28_100000_chosen", in: work)
        h.layoutOverride = layout
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(Array(h.calls.prefix(2)) == ["GET /v1/whoami", "POST /v1/calls"])
        #expect(try folder.readTranscript() != nil)
        let key = "business@\(Scene.businessID)/2026-11-28_100000_chosen"
        #expect(h.statuses(of: key).last == .done)
        #expect(h.items.allSatisfy { $0.id == key })
        // Without the layout the same meeting is not found: the root form scans only the standard folders.
        let other = try MacTranscriberHarness(); defer { other.cleanup() }
        let work2 = try other.chosenFolder("Work")
        try other.namedCall("2026-11-28_100000_chosen", in: work2)
        try other.scriptCallDone()
        await other.settle(other.transcriber())
        #expect(other.calls.isEmpty)
    }

    @Test func passStillTranscribesTheStandardFolders() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, _) = try Scene.layout(h)
        let folder = try h.callMeeting(context: "business")
        h.layoutOverride = layout
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: "business/" + folder.name).last == .done)
    }

    @Test func transcribeAgainRequestInAnEarlierFolderIsTaken() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, _) = try Scene.layout(h)
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        h.layoutOverride = layout
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.isFromMix(folder))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.statuses(of: "business/" + folder.name).last == .done)
    }

    @Test func transcribeAskedByKeyFindsTheChosenFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        try h.namedCall("2026-11-28_100000_chosen", in: work)
        h.layoutOverride = layout
        try h.scriptCallDone()
        let transcriber = h.transcriber()
        await transcriber.transcribe(id: "business@\(Scene.businessID)/2026-11-28_100000_chosen")
        await transcriber.waitForIdle()
        #expect(h.statuses(of: "business@\(Scene.businessID)/2026-11-28_100000_chosen").last == .done)
    }
}

struct MacTranscribeAgainLayoutTests {
    @Test func requestMarksAMeetingInAnEarlierFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let earlier = try h.oldCall()
        let transcriber = h.transcriber()
        let actions = MacTranscribeAgainActions(
            layout: layout, staging: h.macStaging, timeZone: MacTranscriberHarness.utc, clock: h.clock,
            transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog(), layout: layout))
        let key = "business/" + earlier.name
        #expect(actions.refusal(key: key) == nil)
        try await actions.request(key: key)
        #expect(h.exists(earlier, ".earshot-transcribe-again"))
        #expect(!h.keptNames(earlier).isEmpty)
        // A meeting in the chosen current folder is reached by its own key.
        let current = try h.namedCall("2026-11-28_100000_cur", in: work, transcribed: false)
        try h.oldCallTranscript(current)
        let currentKey = "business@\(Scene.businessID)/2026-11-28_100000_cur"
        try await actions.request(key: currentKey)
        #expect(h.exists(current, ".earshot-transcribe-again"))
        #expect(actions.refusal(key: "business/2026-11-28_100000_cur") == .notFound)
    }
}

struct PhoneSummarizerLayoutTests {
    private func notes(_ folder: MeetingFolder) -> String? {
        try? String(contentsOf: folder.fileURL("notes.md"), encoding: .utf8)
    }

    @Test func summarizesByAChosenFolderKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let folder = try h.namedCall("2026-11-28_100000_cur", in: work, transcribed: true)
        let key = "business@\(Scene.businessID)/2026-11-28_100000_cur"
        let log = MacSummaryLog()
        let id = TestEnv.jobID
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "## Summary\nWe agreed."))
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = h.macSummarizer(log: log, layout: layout)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(h.calls.first == "POST /v1/summaries")
        #expect(try #require(notes(folder)).contains("We agreed."))
        #expect(log.notes == [key])
        #expect(log.statuses.allSatisfy { $0.key == key })
    }

    @Test func aKeyOfAnotherLocationIsNoSuchMeeting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let folder = try h.namedCall("2026-11-28_100000_cur", in: work, transcribed: true)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log, layout: layout)
        await summarizer.summarize(folderName: "business/2026-11-28_100000_cur")
        await summarizer.summarize(folderName: "2026-11-28_100000_cur")
        #expect(h.calls.isEmpty)
        #expect(log.statuses.isEmpty)
        #expect(notes(folder) == nil)
    }
}

struct MacMeetingEditorLayoutTests {
    private func editor(_ h: MacTranscriberHarness, _ layout: MeetingsLayout) -> MacMeetingEditor {
        h.layoutOverride = layout
        return MacMeetingEditor(layout: layout, staging: h.macStaging, timeZone: MacTranscriberHarness.utc,
                                clock: h.clock, transcriber: h.transcriber(),
                                summarizer: h.macSummarizer(log: MacSummaryLog(), layout: layout), deletions: h.deletions)
    }

    @Test func renameDeleteAndDeleteRecordingInAnEarlierFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, _) = try Scene.layout(h)
        let folder = try h.namedCall(Scene.name, in: h.root.appendingPathComponent("business"), title: "Old", transcribed: true)
        let e = editor(h, layout)
        #expect(try e.rename(key: Scene.standardKey, to: "Renamed") == "Renamed")
        #expect(try folder.readRecord()?.title == "Renamed")
        #expect(try await e.deleteRecording(key: Scene.standardKey) == 2)
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("far_remote.flac").path))
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("transcript.json").path))
        _ = try await e.delete(key: Scene.standardKey)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
    }

    @Test func deletingOneOfTwoSameNamedLeavesTheOther() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        let earlier = try h.namedCall(Scene.name, in: h.root.appendingPathComponent("business"), title: "Earlier")
        let current = try h.namedCall(Scene.name, in: work, title: "Current")
        let e = editor(h, layout)
        try e.rename(key: Scene.chosenKey, to: "Current renamed")
        #expect(try earlier.readRecord()?.title == "Earlier")
        #expect(try current.readRecord()?.title == "Current renamed")
        _ = try await e.delete(key: Scene.standardKey)
        #expect(!FileManager.default.fileExists(atPath: earlier.url.path))
        #expect(FileManager.default.fileExists(atPath: current.url.path))
        #expect(e.deletionRefusal(key: Scene.chosenKey) == nil)
        #expect(e.deletionRefusal(key: Scene.standardKey) == .notFound)
    }

    @Test func aMeetingBeingDeliveredToTheChosenFolderIsRefusedButTheSameNameElsewhereIsNot() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let (layout, work) = try Scene.layout(h)
        try h.namedCall(Scene.name, in: work)
        try h.namedCall(Scene.name, in: h.root.appendingPathComponent("business"))
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business), name: "2026-11-28_090000_src",
                                               marker: "business\n\(Scene.name)\nbusiness@\(Scene.businessID)")
        let e = editor(h, layout)
        #expect(e.deletionRefusal(key: Scene.chosenKey) == .beingDelivered)
        #expect(e.deletionRefusal(key: Scene.standardKey) == nil)
        await #expect(throws: MacMeetingEditError.beingDelivered) { try await e.delete(key: Scene.chosenKey) }
    }

    @Test func theRootFormStillMeansTheStandardLayout() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.namedCall(Scene.name, in: h.root.appendingPathComponent("business"), title: "Old")
        let e = h.macEditor(transcriber: h.transcriber(), summarizer: h.macSummarizer(log: MacSummaryLog()))
        try e.rename(key: Scene.standardKey, to: "Done")
        #expect(try folder.readRecord()?.title == "Done")
        #expect(e.deletionRefusal(key: Scene.chosenKey) == .notFound)
    }
}
