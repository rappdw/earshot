import Foundation
import Testing
import EarshotCore

struct MacTranscribeAgainActionsTests {
    private let id = TestEnv.jobID

    private struct World {
        let h: MacTranscriberHarness
        let transcriber: MacTranscriber
        let actions: MacTranscribeAgainActions
    }

    private func world(_ h: MacTranscriberHarness) -> World {
        let transcriber = h.transcriber()
        return World(h: h, transcriber: transcriber, actions: h.actions(transcriber: transcriber))
    }

    private func expectRefused(_ w: World, _ folder: MeetingFolder, _ error: MacTranscribeAgainError,
                               wasRequested: Bool = false) async {
        let json = w.h.bytes(folder, "transcript.json")
        let md = w.h.bytes(folder, "transcript.md")
        let kept = w.h.keptNames(folder)
        await #expect(throws: error) { try await w.actions.request(key: w.h.id(folder)) }
        #expect(w.h.exists(folder, ".earshot-transcribe-again") == wasRequested)
        #expect(w.h.bytes(folder, "transcript.json") == json)
        #expect(w.h.bytes(folder, "transcript.md") == md)
        #expect(w.h.keptNames(folder) == kept)
        // Every reservation was released.
        let free = await w.transcriber.reserveForDeletion(id: w.h.id(folder))
        #expect(free)
        await w.transcriber.endReservation(id: w.h.id(folder))
    }

    // MARK: Requests

    @Test func requestKeepsAndMarks() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let json = h.bytes(folder, "transcript.json")
        let w = world(h)
        try await w.actions.request(key: h.id(folder))
        #expect(h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.bytes(folder, "earlier-transcript.json") == json)
        #expect(h.bytes(folder, "transcript.json") == json)
        #expect(h.calls.isEmpty)
        let isRequested = await w.transcriber.isRequested(id: h.id(folder))
        #expect(!isRequested)
    }

    @Test func severalAreRequestedInOrder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folders = try (0..<3).map { try h.oldCall(title: "Call \($0)") }
        let hold = HoldFirstTransport(rest: h.transport)
        h.overrideTransport = hold
        for _ in 0..<3 {
            h.transport.enqueue(JobScript.accepted(id))
            h.transport.enqueue(CallScript.job(id, "done"))
            h.transport.enqueue(try CallScript.transcript(id))
            h.transport.enqueue(JobScript.deleted(id))
            h.transport.enqueue(CallScript.whoami("1.3"))
        }
        let w = world(h)
        let keys = [h.id(folders[2]), h.id(folders[0]), h.id(folders[1]), h.id(folders[2])]
        let report = await w.actions.request(keys: keys)
        #expect(report.requested == [keys[0], keys[1], keys[2]])
        #expect(report.refused.isEmpty)
        #expect(report.message == nil)
        await hold.gate.waitForRequest()
        // Every request file exists before the first POST, which is still held.
        for folder in folders { #expect(h.exists(folder, ".earshot-transcribe-again")) }
        #expect(!h.calls.contains("POST /v1/calls"))
        hold.gate.release(with: CallScript.whoami("1.3"))
        await w.transcriber.waitForIdle()
        for folder in folders { #expect(h.isFromMix(folder)) }
    }

    @Test func reportSaysMOfNWithOneLinePerRefusal() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let good = try h.oldCall(title: "Good one")
        let inPerson = try h.inPersonMeeting(title: "Standup \u{201C}x\u{201D}")
        try h.oldCallTranscript(inPerson)
        let plain = try h.callMeeting(title: "No transcript")
        h.answerEveryCall()
        let w = world(h)
        let report = await w.actions.request(keys: [h.id(inPerson), h.id(good), "business/nothing-here", h.id(plain)])
        #expect(report.requested == [h.id(good)])
        #expect(report.total == 4)
        #expect(report.refused.map(\.error) == [.notACall, .notFound, .noTranscript])
        let lines = try #require(report.message).split(separator: "\n").map(String.init)
        #expect(lines == [
            "Transcribing 1 of 4 meetings again.",
            "\u{201C}Standup \u{201C}x\u{201D}\u{201D}: " + MacTranscribeAgainError.notACall.message,
            "\u{201C}nothing-here\u{201D}: " + MacTranscribeAgainError.notFound.message,
            "\u{201C}No transcript\u{201D}: " + MacTranscribeAgainError.noTranscript.message,
        ])
        await w.transcriber.waitForIdle()
        #expect(h.isFromMix(good))
    }

    @Test func nothingRequestedRunsNoPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let w = world(h)
        let report = await w.actions.request(keys: ["business/nothing-here"])
        #expect(report.requested.isEmpty)
        #expect(report.message == MacTranscribeAgainError.notFound.message)
        #expect(h.calls.isEmpty)
    }

    @Test func quitBetweenCopyAndMarkReusesTheCopy() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try folder.keepTranscript()
        let w = world(h)
        try await w.actions.request(key: h.id(folder))
        #expect(h.keptNames(folder) == ["earlier-transcript.json", "earlier-transcript.md"])
        #expect(h.exists(folder, ".earshot-transcribe-again"))
    }

    // MARK: Refusals

    @Test func refusedWhenGone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let w = world(h)
        #expect(w.actions.refusal(key: "business/nothing-here") == .notFound)
        #expect(w.actions.refusal(key: "") == .notFound)
        await #expect(throws: MacTranscribeAgainError.notFound) { try await w.actions.request(key: "business/nothing-here") }
    }

    @Test func refusedWhileUnfinished() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let w = world(h)
        #expect(w.actions.refusal(key: h.id(folder)) == .stillRecording)
        await expectRefused(w, folder, .stillRecording)
    }

    @Test func refusedWhenAlreadyRequested() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        await expectRefused(world(h), folder, .alreadyRequested, wasRequested: true)
    }

    @Test func refusedWithoutTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        await expectRefused(world(h), folder, .noTranscript)
    }

    @Test func refusedInPerson() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.oldCallTranscript(folder)
        await expectRefused(world(h), folder, .notACall)
    }

    @Test func refusedWithOneChannel() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 100)
        try h.oldCallTranscript(folder)
        await expectRefused(world(h), folder, .notACall)
    }

    @Test func refusedForMix() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
            .write(to: folder.fileURL("transcript.json"))
        await expectRefused(world(h), folder, .alreadyFromMix)
    }

    @Test func refusedForUnreadable() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data("{ nope".utf8).write(to: folder.fileURL("transcript.json"))
        await expectRefused(world(h), folder, .unreadableTranscript)
    }

    @Test func refusedWithAnEarmarkJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.save(folder, slot: "call", key: "k", phase: .waiting)
        await expectRefused(world(h), folder, .beingTranscribed)
    }

    @Test func refusedWhileTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber()
        let actions = h.actions(transcriber: transcriber)
        await transcriber.runPass()
        await gate.waitForRequest()
        await #expect(throws: MacTranscribeAgainError.beingTranscribed) { try await actions.request(key: h.id(folder)) }
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await transcriber.waitForIdle()
    }

    @Test func refusedWhileSummarizing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let gate = GatedTransport()
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog(), transport: gate)
        let actions = h.actions(transcriber: transcriber, summarizer: summarizer)
        await summarizer.runPass()
        await gate.waitForRequest()
        let json = h.bytes(folder, "transcript.json")
        await #expect(throws: MacTranscribeAgainError.beingSummarized) { try await actions.request(key: h.id(folder)) }
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.bytes(folder, "transcript.json") == json)
        #expect(h.keptNames(folder).isEmpty)
        // The transcriber's reservation was released.
        let free = await transcriber.reserveForDeletion(id: h.id(folder))
        #expect(free)
        await transcriber.endReservation(id: h.id(folder))
        await summarizer.forget(folderName: h.id(folder))
    }

    @Test func couldNotKeepChangesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        for n in 1...MeetingFolder.keptTranscriptLimit {
            try Data("other \(n)".utf8).write(to: folder.fileURL(MeetingFolder.keptTranscriptJSONName(n)))
        }
        await expectRefused(world(h), folder, .couldNotKeep)
    }
}
