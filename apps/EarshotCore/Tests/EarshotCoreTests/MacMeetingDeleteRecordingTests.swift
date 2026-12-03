import Foundation
import Testing
import EarshotCore

struct MacMeetingDeleteRecordingTests {
    private struct Rig {
        let transcriber: MacTranscriber
        let editor: MacMeetingEditor
    }

    private func rig(_ h: MacTranscriberHarness) -> Rig {
        let transcriber = h.transcriber()
        let editor = h.macEditor(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        return Rig(transcriber: transcriber, editor: editor)
    }

    @Test func removesAudioKeepsRest() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try Data("notes".utf8).write(to: folder.fileURL("notes.md"))
        try Data(count: 4).write(to: folder.fileURL("monitor_stereo.wav"))
        let record = try Data(contentsOf: folder.fileURL("meeting.json"))
        let r = rig(h)
        let count = try await r.editor.deleteRecording(key: h.id(folder))
        #expect(count == 3)
        #expect(h.listing(folder) == ["meeting.json", "notes.md", "transcript.json", "transcript.md"])
        #expect(try Data(contentsOf: folder.fileURL("meeting.json")) == record)
        #expect(h.transport.requests.isEmpty)
        let queued = await h.deletions.pending()
        #expect(queued.isEmpty)
    }

    @Test func refusedWhileTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting(context: "personal")
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let r = rig(h)
        await r.transcriber.runPass()
        await gate.waitForRequest()
        await #expect(throws: AudioRemovalError.beingTranscribed) {
            try await r.editor.deleteRecording(key: h.id(folder))
        }
        #expect(h.exists(folder, "far_remote.flac"))
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await r.transcriber.waitForIdle()
    }

    @Test func refusedWhileDelivering() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\n" + folder.name)
        let r = rig(h)
        await #expect(throws: AudioRemovalError.beingDelivered) {
            try await r.editor.deleteRecording(key: h.id(folder))
        }
        #expect(h.exists(folder, "far_remote.flac"))
    }

    @Test func refusedWhenCLIRecording() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let r = rig(h)
        await #expect(throws: AudioRemovalError.stillRecording) {
            try await r.editor.deleteRecording(key: folder.name)
        }
    }

    @Test func reservationEndsOnSuccessAndRefusal() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let r = rig(h)
        _ = try await r.editor.deleteRecording(key: h.id(folder))
        let afterSuccess = await r.transcriber.reserveForDeletion(id: h.id(folder))
        #expect(afterSuccess)
        await r.transcriber.endReservation(id: h.id(folder))
        // The audio is gone now: a second delete is refused after the reservation was taken.
        await #expect(throws: AudioRemovalError.noAudio) {
            try await r.editor.deleteRecording(key: h.id(folder))
        }
        let afterRefusal = await r.transcriber.reserveForDeletion(id: h.id(folder))
        #expect(afterRefusal)
    }

    @Test func refusedWithoutTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        let r = rig(h)
        await #expect(throws: AudioRemovalError.noTranscript) {
            try await r.editor.deleteRecording(key: h.id(folder))
        }
        #expect(h.exists(folder, "far_remote.flac"))
    }

    @Test func notFound() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let r = rig(h)
        for key in ["2026-01-01_000000_none", "business/none", "../x", ""] {
            await #expect(throws: AudioRemovalError.notFound) { try await r.editor.deleteRecording(key: key) }
        }
    }
}
