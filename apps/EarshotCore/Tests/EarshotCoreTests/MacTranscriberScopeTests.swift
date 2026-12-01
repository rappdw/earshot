import Foundation
import Testing
import EarshotCore

struct MacTranscriberScopeTests {
    private func expectUntouched(_ h: MacTranscriberHarness, _ folder: MeetingFolder,
                                 listing: [String]) {
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.listing(folder) == listing)
    }

    @Test func cliPendingMeetingIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliMeeting(profile: "obsbot")
        let before = h.listing(folder)
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        expectUntouched(h, folder, listing: before)
        let shown = await transcriber.items()
        #expect(shown.isEmpty)
    }

    @Test func iPhoneMeetingIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.iPhoneMeeting()
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func unreadableRecordIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data("not json".utf8).write(to: folder.fileURL("meeting.json"))
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func missingRecordIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func unfinishedMarkerIsNeverTranscribed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data().write(to: folder.fileURL(".earshot-recording"))
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func incomingCopyIsNeverTranscribed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let hidden = h.root.appendingPathComponent("business/.earshot-incoming-\(folder.name)", isDirectory: true)
        try FileManager.default.moveItem(at: folder.url, to: hidden)
        await h.settle(h.transcriber())
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: hidden.appendingPathComponent(".earmark.json").path))
    }

    @Test func ignoredIsNotTranscribed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data().write(to: folder.fileURL(".earshot-ignore"))
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func alreadyTranscribedListsNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data("{}\n".utf8).write(to: folder.fileURL("transcript.json"))
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func headerlessWAVIsNeverUploaded() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let empty = try h.inPersonMeeting(farBytes: 0, format: "wav")
        let short = try h.inPersonMeeting(farBytes: 43, format: "wav")
        let before = [h.listing(empty), h.listing(short)]
        await h.settle(h.transcriber())
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
        #expect([h.listing(empty), h.listing(short)] == before)
    }

    @Test func notSetUpDoesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.configured = false
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func noRootDoesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.rootAvailable = false
        let before = h.listing(folder)
        await h.settle(h.transcriber())
        expectUntouched(h, folder, listing: before)
    }

    @Test func rootThatIsNotAFolderDoesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try FileManager.default.removeItem(at: h.root)
        await h.settle(h.transcriber())
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
    }

    @Test func rowGoneWhenFolderIsGone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.error(422, "no"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let shown = await transcriber.items()
        #expect(shown.count == 1)
        try FileManager.default.removeItem(at: folder.url)
        await h.settle(transcriber)
        let after = await transcriber.items()
        #expect(after.isEmpty)
        #expect(h.statuses(of: folder).last == .notNeeded)
    }
}
