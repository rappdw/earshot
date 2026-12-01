import Foundation
import Testing
import EarshotCore

struct MacMeetingRenameTests {
    private func editor(_ h: MacTranscriberHarness) -> MacMeetingEditor {
        h.macEditor(transcriber: h.transcriber(), summarizer: h.macSummarizer(log: MacSummaryLog()))
    }

    private func recordObject(_ folder: MeetingFolder) throws -> [String: Any] {
        let data = try Data(contentsOf: folder.fileURL("meeting.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func renameRewritesTitleOnly() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "personal", title: "Before")
        try h.save(folder, slot: "call", key: "k", phase: .waiting)
        let before = try recordObject(folder)
        let transcriptBefore = try Data(contentsOf: folder.fileURL("transcript.json"))
        let stateBefore = try Data(contentsOf: folder.fileURL(".earmark.json"))
        let key = h.id(folder)
        let stored = try editor(h).rename(key: key, to: "  After\u{7}\n ")
        #expect(stored == "After")
        var after = try recordObject(folder)
        #expect(after["title"] as? String == "After")
        after["title"] = nil
        var rest = before
        rest["title"] = nil
        #expect(NSDictionary(dictionary: after).isEqual(to: rest))
        #expect(try Data(contentsOf: folder.fileURL("transcript.json")) == transcriptBefore)
        #expect(try Data(contentsOf: folder.fileURL(".earmark.json")) == stateBefore)
        #expect(h.listing(folder).contains("near_me.flac"))
        #expect(FileManager.default.fileExists(atPath: folder.url.path))
    }

    @Test func renameOfMissingFolderIsNotFound() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let e = editor(h)
        for key in ["2026-01-01_000000_none", "business/none", "../x", "business", ""] {
            #expect(throws: MacMeetingEditError.notFound) { try e.rename(key: key, to: "T") }
        }
    }

    @Test func renameRefusedWhileCLIStillRecording() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let before = try Data(contentsOf: folder.fileURL("meeting.json"))
        #expect(throws: MacMeetingEditError.stillRecording) { try editor(h).rename(key: folder.name, to: "T") }
        #expect(try Data(contentsOf: folder.fileURL("meeting.json")) == before)
    }

    @Test func renameAllowedWhenTheCLIRecordingIsOld() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting(age: 3_600)
        let stored = try editor(h).rename(key: folder.name, to: "Late")
        #expect(stored == "Late")
    }

    @Test func renameRefusedWhileUnfinishedMarkerExists() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        #expect(throws: MacMeetingEditError.stillRecording) { try editor(h).rename(key: h.id(folder), to: "T") }
    }

    @Test func renameWithoutMeetingJSONIsNoRecord() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let url = try LibraryFixtures.meeting(
            "2026-11-01_090000_old", in: h.root,
            files: ["far_remote.wav": LibraryFixtures.wav(byteRate: 1000, dataBytes: 5_000)],
            modifiedAt: ["far_remote.wav": h.clock.now().addingTimeInterval(-86_400)])
        #expect(throws: MacMeetingEditError.noRecord) {
            try editor(h).rename(key: url.lastPathComponent, to: "T")
        }
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathComponent("meeting.json").path))
    }

    @Test func renameWithEmptyTitleIsRefused() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(title: "Keep")
        #expect(throws: MacMeetingEditError.emptyTitle) { try editor(h).rename(key: h.id(folder), to: " \t\u{1} ") }
        #expect(try recordObject(folder)["title"] as? String == "Keep")
    }

    @Test func renameKeepsTheRunningTranscriptionJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(title: "Before")
        let key = try h.callKey(folder)
        try h.save(folder, slot: "call", key: key, phase: .waiting)
        _ = try editor(h).rename(key: h.id(folder), to: "After")
        #expect(try h.callKey(folder) == key)
        h.transport.enqueue(failure: CancellationError())
        await h.settle(h.transcriber())
        #expect(h.calls == ["GET /v1/jobs/\(TestEnv.jobID.rawValue)"])
        let state = try #require(h.callState(folder))
        #expect(state.key == key)
        #expect(state.jobID == TestEnv.jobID)
        #expect(state.phase == .waiting)
    }
}
