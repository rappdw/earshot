import Foundation
import Testing
import EarshotCore

struct MacPendingActionsTests {
    private func actions(_ h: MacTranscriberHarness, _ transcriber: MacTranscriber) -> MacPendingActions {
        MacPendingActions(root: h.root, staging: h.macStaging, timeZone: MacTranscriberHarness.utc,
                          clock: h.clock, transcriber: transcriber)
    }

    private func list(_ h: MacTranscriberHarness, includeIgnored: Bool = false) throws -> MacPendingList {
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: MacTranscriberHarness.utc).scan()
        return MacPendingList.make(from: scan, now: h.clock.now(), includeIgnored: includeIgnored)
    }

    private func isRegularEmptyFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        return ((try? Data(contentsOf: url)) ?? Data([1])).isEmpty
    }

    // MARK: Transcribe refusals

    @Test func transcribeRefusedWhenGone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = actions(h, h.transcriber())
        for key in ["2026-01-01_000000_none", "business/none", "../x", ""] {
            #expect(a.transcribeRefusal(key: key) == .notFound)
            await #expect(throws: MacPendingError.notFound) { try await a.transcribe(key: key) }
        }
        #expect(h.transport.requests.isEmpty)
    }

    @Test func transcribeRefusedWhileUnfinished() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .stillRecording)
        await #expect(throws: MacPendingError.stillRecording) { try await a.transcribe(key: h.id(folder)) }
        #expect(h.transport.requests.isEmpty)
    }

    @Test func transcribeRefusedWhileCLIRecords() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: folder.name) == .stillRecording)
        await #expect(throws: MacPendingError.stillRecording) { try await a.transcribe(key: folder.name) }
    }

    @Test func transcribeRefusedWhileDelivering() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try MacLibraryFixtures.stagedRecording(staging: h.macStaging, destination: .context(.business),
                                               name: "2026-11-28_090000_src", marker: "business\n" + folder.name)
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .beingDelivered)
        await #expect(throws: MacPendingError.beingDelivered) { try await a.transcribe(key: h.id(folder)) }
    }

    @Test func transcribeRefusedWithTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting()
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .alreadyTranscribed)
        await #expect(throws: MacPendingError.alreadyTranscribed) { try await a.transcribe(key: h.id(folder)) }
    }

    @Test func transcribeRefusedWhenIgnored() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try folder.markIgnored()
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .ignored)
        await #expect(throws: MacPendingError.ignored) { try await a.transcribe(key: h.id(folder)) }
    }

    @Test func transcribeRefusedWithoutAudio() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 10, farBytes: 10, format: "wav", profile: "obsbot")
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .noAudio)
        await #expect(throws: MacPendingError.noAudio) { try await a.transcribe(key: h.id(folder)) }
    }

    @Test func transcribeRefusesInTheDocumentedOrder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        // Transcript, ignored and no audio at once: the transcript is reported first.
        let folder = try h.transcribedMeeting()
        try folder.markIgnored()
        let a = actions(h, h.transcriber())
        #expect(a.transcribeRefusal(key: h.id(folder)) == .alreadyTranscribed)
        try FileManager.default.removeItem(at: folder.fileURL("transcript.json"))
        try FileManager.default.removeItem(at: folder.fileURL("transcript.md"))
        try Data(repeating: 1, count: 10).write(to: folder.fileURL("far_remote.flac"))
        try Data(repeating: 1, count: 10).write(to: folder.fileURL("near_me.flac"))
        #expect(a.transcribeRefusal(key: h.id(folder)) == .ignored)
        try folder.clearIgnored()
        #expect(a.transcribeRefusal(key: h.id(folder)) == .noAudio)
    }

    @Test func transcribeStartsTheJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.scriptSingleDone()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, transcriber)
        #expect(a.transcribeRefusal(key: h.id(folder)) == nil)
        try await a.transcribe(key: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.first == "POST /v1/transcriptions")
        #expect(h.exists(folder, "transcript.json"))
    }

    // MARK: Ignore

    @Test func ignoreWritesTheMarker() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        #expect(try list(h).rows.count == 1)
        try await actions(h, h.transcriber()).ignore(key: h.id(folder))
        #expect(isRegularEmptyFile(folder.fileURL(".earshot-ignore")))
        let hidden = try list(h)
        #expect(hidden.rows.isEmpty)
        #expect(hidden.hiddenIgnoredCount == 1)
        #expect(hidden.hiddenText == "1 ignored recording hidden.")
    }

    @Test func ignoreRefusedWhileTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, transcriber)
        try await a.transcribe(key: h.id(folder))
        await gate.waitForRequest()
        await #expect(throws: MacPendingError.beingTranscribed) { try await a.ignore(key: h.id(folder)) }
        #expect(!h.exists(folder, ".earshot-ignore"))
        gate.release(with: JobScript.error(413, "too large"))
        await transcriber.waitForIdle()
    }

    @Test func ignoreRefusedWhileUnfinishedOrCLIRecording() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let live = try h.recordingCLIMeeting()
        let unfinished = try h.cliWavInPerson()
        try Data().write(to: unfinished.fileURL(RecordingFinisher.markerFileName))
        let a = actions(h, h.transcriber())
        await #expect(throws: MacPendingError.stillRecording) { try await a.ignore(key: live.name) }
        await #expect(throws: MacPendingError.stillRecording) { try await a.ignore(key: h.id(unfinished)) }
        #expect(!h.exists(live, ".earshot-ignore"))
        #expect(!h.exists(unfinished, ".earshot-ignore"))
    }

    @Test func ignoreEndsTheReservationOnSuccess() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, transcriber)
        try await a.ignore(key: h.id(folder))
        try a.stopIgnoring(key: h.id(folder))
        // A held reservation would make the pass skip this meeting.
        h.scriptSingleDone()
        try await a.transcribe(key: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.first == "POST /v1/transcriptions")
    }

    @Test func ignoreEndsTheReservationOnFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        // The marker's name is taken by a folder, so the atomic write cannot replace it.
        let blocker = folder.fileURL(".earshot-ignore")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocker.appendingPathComponent("inner"))
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, transcriber)
        await #expect(throws: MacPendingError.couldNotIgnore) { try await a.ignore(key: h.id(folder)) }
        h.scriptSingleDone()
        try await a.transcribe(key: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.first == "POST /v1/transcriptions")
    }

    @Test func ignoreWithdrawsTheRequest() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.configured = false
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let a = actions(h, transcriber)
        try await a.transcribe(key: h.id(folder))
        let taken = await transcriber.isRequested(id: h.id(folder))
        #expect(taken)
        try await a.ignore(key: h.id(folder))
        let left = await transcriber.isRequested(id: h.id(folder))
        #expect(!left)
    }

    @Test func ignoreOfMissingFolderIsNotFound() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let a = actions(h, h.transcriber())
        for key in ["2026-01-01_000000_none", "business/none", "../x", ""] {
            await #expect(throws: MacPendingError.notFound) { try await a.ignore(key: key) }
            #expect(throws: MacPendingError.notFound) { try a.stopIgnoring(key: key) }
        }
    }

    @Test func stopIgnoringRemovesTheMarker() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let a = actions(h, h.transcriber())
        try await a.ignore(key: h.id(folder))
        #expect(h.exists(folder, ".earshot-ignore"))
        try a.stopIgnoring(key: h.id(folder))
        #expect(!h.exists(folder, ".earshot-ignore"))
        #expect(try list(h).rows.count == 1)
    }

    @Test func showIgnoredListsThem() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try await actions(h, h.transcriber()).ignore(key: h.id(folder))
        let shown = try list(h, includeIgnored: true)
        #expect(shown.rows.map(\.id) == [h.id(folder)])
        #expect(shown.rows.first?.isIgnored == true)
        #expect(shown.hiddenIgnoredCount == 0)
    }

    // MARK: Delete and messages

    @Test func deleteRecordingIsTheLibraryDelete() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let transcriber = h.transcriber()
        let editor = h.macEditor(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        #expect(try list(h).rows.count == 1)
        try await editor.delete(key: h.id(folder))
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(try list(h).rows.isEmpty)
    }

    @Test func messagesForEveryCase() {
        #expect(MacPendingError.allCases.count == 9)
        let expected: [MacPendingError: String] = [
            .notFound: "This meeting is no longer in the meetings folder.",
            .stillRecording: "This meeting is still being recorded. Try again when the recording has stopped.",
            .beingDelivered: "SoundMargin is still moving this recording into the meetings folder. Try again in a moment.",
            .beingTranscribed: "This meeting is being transcribed. Try again when it is finished.",
            .alreadyTranscribed: "This meeting already has a transcript.",
            .noAudio: "This meeting has no recording to transcribe.",
            .ignored: "This meeting is ignored. Click Stop Ignoring first.",
            .couldNotIgnore: "SoundMargin could not mark this meeting as ignored.",
            .couldNotStopIgnoring: "SoundMargin could not stop ignoring this meeting.",
        ]
        for error in MacPendingError.allCases { #expect(error.message == expected[error]) }
        #expect(!MacPendingError.allCases.contains { $0.message.contains("\u{2014}") })
    }
}
