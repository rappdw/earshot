import Foundation
import Testing
import EarshotCore

struct MacTranscribeAgainSurveyTests {
    private func survey(_ h: MacTranscriberHarness) throws -> MacTranscribeAgainSurvey {
        MacTranscribeAgainSurvey.make(from: try h.scan())
    }

    private func mixTranscript(_ folder: MeetingFolder) throws {
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
            .write(to: folder.fileURL("transcript.json"))
    }

    @Test func offeredForAnOldMacCall() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let result = try survey(h)
        #expect(result.offered == [h.id(folder)])
        #expect(result.requested.isEmpty)
        #expect(result.state(forKey: h.id(folder)) == .offered)
        #expect(result.state(forKey: "business/nothing") == .notOffered)
    }

    @Test func offeredForACLICallWithoutRecord() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(profile: "obsbot")
        try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
        #expect(try survey(h).offered == [h.id(folder)])
    }

    @Test func notOfferedForAMixTranscript() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try mixTranscript(folder)
        #expect(try survey(h) == .empty)
    }

    @Test func notOfferedInPerson() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.oldCallTranscript(folder)
        #expect(try survey(h) == .empty)
    }

    @Test func notOfferedWithOneUsableChannel() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 1000)
        try h.oldCallTranscript(folder)
        #expect(try survey(h) == .empty)
    }

    @Test func notOfferedWithoutTranscript() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.callMeeting()
        #expect(try survey(h) == .empty)
    }

    @Test func notOfferedWithAnEarmarkJob() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.save(folder, slot: "call", key: "k", phase: .waiting)
        #expect(try survey(h) == .empty)
    }

    @Test func notOfferedForAnUnreadableTranscript() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data("{ nope".utf8).write(to: folder.fileURL("transcript.json"))
        #expect(try survey(h) == .empty)
    }

    @Test func ignoreMarkerDoesNotMatter() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data().write(to: folder.fileURL(".earshot-ignore"))
        #expect(try survey(h).offered == [h.id(folder)])
    }

    @Test func requestedIsNotOffered() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        let result = try survey(h)
        #expect(result.requested == [h.id(folder)])
        #expect(result.offered.isEmpty)
        #expect(result.state(forKey: h.id(folder)) == .requested)
        #expect(!MacTranscribeAgainState.requested.allowsSummarize)
        #expect(MacTranscribeAgainState.offered.allowsSummarize)
    }

    @Test func requestedWithoutATranscriptIsRequested() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try folder.markTranscribeAgain()
        #expect(try survey(h).requested == [h.id(folder)])
    }

    @Test func staleRequestWithMixIsNotOffered() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try mixTranscript(folder)
        try folder.markTranscribeAgain()
        #expect(try survey(h) == .empty)
    }

    @Test func offeredKeysKeepOrderAndDropOthers() {
        let survey = MacTranscribeAgainSurvey(offered: ["a", "b", "c"], requested: ["d"])
        #expect(survey.offeredKeys(["c", "x", "a", "d", "c", "b"]) == ["c", "a", "b"])
        #expect(survey.offeredKeys([]).isEmpty)
    }

    @Test func theTranscriptIsReadLastAndOnlyWhenNeeded() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let plain = try h.callMeeting()
        let inPerson = try h.inPersonMeeting()
        try h.oldCallTranscript(inPerson)
        let withJob = try h.oldCall()
        try h.save(withJob, slot: "call", key: "k", phase: .waiting)
        let scan = try h.scan()
        let counter = CallCounter()
        for entry in scan.entries where [h.id(plain), h.id(inPerson), h.id(withJob)].contains(MacMeetingsLocation.key(for: entry)) {
            _ = MacTranscribeAgain.state(of: entry, origin: { counter.bump("origin"); return .earlier })
        }
        #expect(counter.count("origin") == 0)
        let old = try h.oldCall()
        let entry = try h.entry(old)
        _ = MacTranscribeAgain.state(of: entry, origin: { counter.bump("origin"); return .earlier })
        #expect(counter.count("origin") == 1)
    }
}
