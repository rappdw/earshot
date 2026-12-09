import Foundation
import Testing
import EarshotCore

struct MacMeetingDeleteTests {
    private let id = TestEnv.jobID

    private struct Rig {
        let transcriber: MacTranscriber
        let summarizer: PhoneSummarizer
        let log: MacSummaryLog
        let editor: MacMeetingEditor
    }

    private func rig(_ h: MacTranscriberHarness) -> Rig {
        let transcriber = h.transcriber()
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        return Rig(transcriber: transcriber, summarizer: summarizer, log: log,
                   editor: h.macEditor(transcriber: transcriber, summarizer: summarizer))
    }

    private func exists(_ folder: MeetingFolder) -> Bool {
        FileManager.default.fileExists(atPath: folder.url.path)
    }

    @Test func deleteQueuesJobIDsThenRemovesFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.save(folder, slot: "call", key: "k", phase: .waiting)
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart, jobID: JobScript.otherID)
        let r = rig(h)
        let ids = try await r.editor.delete(key: h.id(folder))
        #expect(ids == [id, JobScript.otherID])
        #expect(!exists(folder))
        let queued = await h.deletions.pending()
        #expect(queued == [id, JobScript.otherID])
        #expect(TestEnv.contents(folder.url.deletingLastPathComponent()).isEmpty)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func deleteOfMissingFolderIsNotFound() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let r = rig(h)
        for key in ["2026-01-01_000000_none", "business/none", "../x", ""] {
            #expect(r.editor.deletionRefusal(key: key) == .notFound)
            await #expect(throws: MacMeetingEditError.notFound) { try await r.editor.delete(key: key) }
        }
    }

    @Test func deleteRefusedWhileUnfinishedMarkerExists() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let r = rig(h)
        #expect(r.editor.deletionRefusal(key: h.id(folder)) == .stillRecording)
        await #expect(throws: MacMeetingEditError.stillRecording) { try await r.editor.delete(key: h.id(folder)) }
        #expect(exists(folder))
    }

    @Test func deleteRefusedWhileCLIStillRecording() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let r = rig(h)
        #expect(r.editor.deletionRefusal(key: folder.name) == .stillRecording)
        await #expect(throws: MacMeetingEditError.stillRecording) { try await r.editor.delete(key: folder.name) }
        #expect(exists(folder))
        let queued = await h.deletions.pending()
        #expect(queued.isEmpty)
    }

    @Test func deleteRefusedWhileDelivering() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\n" + folder.name)
        let r = rig(h)
        #expect(r.editor.deletionRefusal(key: h.id(folder)) == .beingDelivered)
        await #expect(throws: MacMeetingEditError.beingDelivered) { try await r.editor.delete(key: h.id(folder)) }
        #expect(exists(folder))
    }

    @Test func deleteAllowedWhenMarkerNamesAnotherFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\nsome-other-folder")
        let r = rig(h)
        #expect(r.editor.deletionRefusal(key: h.id(folder)) == nil)
        _ = try await r.editor.delete(key: h.id(folder))
        #expect(!exists(folder))
    }

    @Test func deleteAllowedWhenMarkerIsForAnotherDestination() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        // Same final name, but the staged recording is for personal/.
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.personal),
                                               name: "2026-11-28_090000_src", marker: "personal\n" + folder.name)
        let r = rig(h)
        #expect(r.editor.deletionRefusal(key: h.id(folder)) == nil)
        _ = try await r.editor.delete(key: h.id(folder))
        #expect(!exists(folder))
    }

    @Test func isDeliveringReadsTheMarker() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let staging = h.macStaging
        try MacLibraryFixtures.stagedRecording(staging: staging, destination: .meetingsFolder, name: "src-a",
                                               marker: "root\nfinal-a")
        try MacLibraryFixtures.stagedRecording(staging: staging, destination: .context(.personal), name: "src-b",
                                               marker: "root\nfinal-b")
        try MacLibraryFixtures.stagedRecording(staging: staging, destination: .context(.business), name: "src-c")
        func delivering(_ name: String, _ destination: RecordingDestination) -> Bool {
            RecordingDelivery.isDelivering(folderName: name, destination: destination, staging: staging)
        }
        #expect(delivering("final-a", .meetingsFolder))
        #expect(!delivering("final-a", .context(.business)))
        #expect(!delivering("final-b", .context(.personal)))   // the marker names another destination
        #expect(!delivering("src-c", .context(.business)))     // no marker
        #expect(!delivering("other", .meetingsFolder))
    }

    @Test func deleteRefusedWhileTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting(context: "personal")
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let r = rig(h)
        await r.transcriber.runPass()
        await gate.waitForRequest()
        #expect(r.editor.deletionRefusal(key: h.id(folder)) == nil)
        await #expect(throws: MacMeetingEditError.beingTranscribed) { try await r.editor.delete(key: h.id(folder)) }
        #expect(exists(folder))
        let queued = await h.deletions.pending()
        #expect(queued.isEmpty)
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await r.transcriber.waitForIdle()
    }

    @Test func deleteForgetsTheSummaryJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let gate = GatedTransport()
        let log = MacSummaryLog()
        // A summarizer whose transport holds every request until released.
        let gated = PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(root: { [root = h.root] in root }), passResumesOnlyAppJobs: true, clock: h.clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: h.sink),
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate) },
            statusChanged: { key, status in log.record(key, status) },
            notesWritten: { key in log.recordNotes(key) }))
        let editor = h.macEditor(transcriber: h.transcriber(), summarizer: gated)
        await gated.runPass()
        await gate.waitForRequest()
        let busy = await gated.hasWork
        #expect(busy)

        let ids = try await editor.delete(key: h.id(folder))
        #expect(ids == [id])
        let queued = await h.deletions.pending()
        #expect(queued == [id])
        let stillBusy = await gated.hasWork
        #expect(!stillBusy)
        let shown = await gated.statuses()
        #expect(shown.isEmpty)
        #expect(!exists(folder))
        #expect(log.notes.isEmpty)
    }

    @Test func refusedDeleteEndsTheReservation() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart, key: "k")
        // The queue file cannot be written: a directory sits where it should be.
        try? FileManager.default.removeItem(at: h.queueFile)
        try FileManager.default.createDirectory(at: h.queueFile, withIntermediateDirectories: true)
        let r = rig(h)
        await #expect(throws: MacMeetingEditError.couldNotDelete) { try await r.editor.delete(key: h.id(folder)) }
        #expect(exists(folder))
        // The reservation is gone: a pass uploads the meeting.
        try h.scriptCallDone()
        await h.settle(r.transcriber)
        #expect(h.calls.contains("POST /v1/calls"))
    }

    @Test func successfulDeleteEndsTheReservation() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        let backup = h.dir.appendingPathComponent("backup", isDirectory: true)
        try FileManager.default.copyItem(at: folder.url, to: backup)
        let r = rig(h)
        _ = try await r.editor.delete(key: h.id(folder))
        #expect(!exists(folder))
        // The same meeting appears again under the same key.
        try FileManager.default.copyItem(at: backup, to: folder.url)
        try h.scriptCallDone()
        await h.settle(r.transcriber)
        #expect(h.calls.contains("POST /v1/calls"))
    }

    @Test func macMessagesForEveryCase() {
        #expect(MacMeetingEditError.allCases.count == 8)
        let expected: [MacMeetingEditError: String] = [
            .notFound: "This meeting is no longer in the meetings folder.",
            .stillRecording: "This meeting is still being recorded. Try again when the recording has stopped.",
            .beingDelivered: "SoundMargin is still moving this recording into the meetings folder. Try again in a moment.",
            .beingTranscribed: "This meeting is being transcribed. Try again when it is finished.",
            .noRecord: "This meeting's details could not be read, so it cannot be renamed.",
            .emptyTitle: "Enter a title.",
            .couldNotSave: "SoundMargin could not save the new title.",
            .couldNotDelete: "SoundMargin could not delete the meeting.",
        ]
        #expect(expected.count == 8)
        for error in MacMeetingEditError.allCases {
            #expect(error.message == expected[error])
        }
    }

    @Test func mapsEveryMeetingEditError() {
        for error in MeetingEditError.allCases {
            let mapped = MacMeetingEditError(error)
            switch error {
            case .stillRecording: #expect(mapped == .stillRecording)
            case .notFound: #expect(mapped == .notFound)
            case .noRecord: #expect(mapped == .noRecord)
            case .emptyTitle: #expect(mapped == .emptyTitle)
            case .couldNotSave: #expect(mapped == .couldNotSave)
            case .couldNotDelete: #expect(mapped == .couldNotDelete)
            }
        }
    }
}
