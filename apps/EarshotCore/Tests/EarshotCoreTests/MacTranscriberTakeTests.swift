import Foundation
import Testing
import EarshotCore

struct MacTranscriberTakeTests {
    private let id = TestEnv.jobID

    /// whoami twice (the converting job checks before it converts), accepted, done, transcript, DELETE.
    private func scriptConvertedCall(_ h: MacTranscriberHarness) throws {
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
    }

    private func take(_ h: MacTranscriberHarness, _ transcriber: MacTranscriber, _ folder: MeetingFolder) async {
        await transcriber.transcribe(id: h.id(folder))
        await transcriber.waitForIdle()
    }

    // MARK: Routing

    @Test func transcribeSendsCLICallToCalls() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let converter = FakeUploadConverter()
        try scriptConvertedCall(h)
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(h.calls == ["GET /v1/whoami", "GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(id.rawValue)",
                            "GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        let parts = try h.parts(ofRequestAt: post)
        let near = try #require(parts.first { $0.name == "near" })
        let far = try #require(parts.first { $0.name == "far" })
        #expect(near.filename == "near.wav")
        #expect(far.filename == "far.flac")
        let mix = try #require(WAVBytes(near.body))
        #expect(mix.sampleRate == 16_000 && mix.channels == 1 && mix.bitsPerSample == 16)
        #expect(far.body == Data("fLaC-converted:far_remote.wav".utf8))
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.speaker) == ["REMOTE"])
        #expect(h.exists(folder, "transcript.md"))
        #expect(h.notices.count == 1)
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func transcribeSendsCLIInPersonAsRoom() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.scriptSingleDone()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        #expect(Array(h.calls.prefix(1)) == ["POST /v1/transcriptions"])
        #expect(!h.calls.contains("POST /v1/calls"))
        let parts = try h.parts(ofRequestAt: 0)
        let file = try #require(parts.first { $0.name == "file" })
        #expect(file.filename == "far.flac")
        #expect(file.body == Data("fLaC-converted:far_remote.wav".utf8))
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.speaker) == ["ROOM", "ROOM"])
    }

    @Test func farOnlyCallGoesAsRemote() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliFarOnlyCall()
        h.scriptSingleDone()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        #expect(Array(h.calls.prefix(1)) == ["POST /v1/transcriptions"])
        let doc = try #require(try folder.readTranscript())
        #expect(Set(doc.segments.map(\.speaker)) == ["REMOTE"])
    }

    @Test func nearOnlyGoesAsUserName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(userName: "Alex")
        let folder = try h.cliNearOnly()
        h.scriptSingleDone()
        let converter = FakeUploadConverter()
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(converter.sourceNames == ["near_me.wav"])
        let parts = try h.parts(ofRequestAt: 0)
        let file = try #require(parts.first { $0.name == "file" })
        #expect(file.filename == "near.flac")
        let doc = try #require(try folder.readTranscript())
        #expect(Set(doc.segments.map(\.speaker)) == ["Alex"])
    }

    @Test func missingRecordIsRoutedAsCall() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliMeetingWithoutRecord()
        try scriptConvertedCall(h)
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        #expect(h.calls.contains("POST /v1/calls"))
        #expect(!h.calls.contains("POST /v1/transcriptions"))
        #expect(h.exists(folder, "transcript.json"))
    }

    @Test func iPhoneMeetingGoesAsRoom() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.iPhoneFLACMeeting()
        h.scriptSingleDone()
        let converter = FakeUploadConverter()
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(Array(h.calls.prefix(1)) == ["POST /v1/transcriptions"])
        // A 16 kHz mono FLAC is uploaded as it is.
        #expect(converter.calls.isEmpty)
        let file = try #require(try h.parts(ofRequestAt: 0).first { $0.name == "file" })
        #expect(file.filename == "far_remote.flac")
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.speaker) == ["ROOM", "ROOM"])
    }

    @Test func iPhoneFLACAtAnotherRateIsConverted() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.iPhoneFLACMeeting(rate: 48_000, channels: 1)
        h.scriptSingleDone()
        let converter = FakeUploadConverter()
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(converter.sourceNames == ["far_remote.flac"])
        let file = try #require(try h.parts(ofRequestAt: 0).first { $0.name == "file" })
        #expect(file.filename == "far.flac")
    }

    @Test func macMeetingIsUnchanged() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(format: "wav")
        try h.scriptCallDone()
        let converter = FakeUploadConverter()
        await h.settle(h.transcriber(converter: converter))
        #expect(converter.calls.isEmpty)
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        let parts = try h.parts(ofRequestAt: post)
        #expect(parts.first { $0.name == "near" }?.filename == "near.wav")
        #expect(parts.first { $0.name == "far" }?.filename == "far_remote.wav")
        #expect(h.exists(folder, "transcript.json"))
    }

    // MARK: Keys and resuming

    @Test func requestKeyReadsTheOriginal() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(failure: CancellationError())
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        let original = try #require(folder.audio(.far))
        #expect(original.lastPathComponent == "far_remote.wav")
        let expected = try TranscriptionJob(
            audio: original, options: TranscriptionOptions(initialPrompt: h.settings.glossary, language: h.settings.language),
            stagingDirectory: h.staging).requestKey()
        let saved = try #require(h.farState(folder))
        #expect(saved.key == expected)
        #expect(saved.phase == .waiting)
        #expect(saved.startedAt != nil)
    }

    @Test func cliJobWithSameKeyIsResumed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try h.saveCLIState(folder, slot: "far", key: try h.farKey(folder))
        h.transport.enqueue(JobScript.job(id, "done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["resumed"]))
        h.transport.enqueue(JobScript.deleted(id))
        let converter = FakeUploadConverter()
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)/transcript",
                            "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(converter.calls.isEmpty)
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.text) == ["resumed"])
    }

    @Test func cliStateWithoutStartedAtIsLeftAloneByAPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try h.saveCLIState(folder, slot: "far", key: try h.farKey(folder))
        let before = try h.snapshot(folder)
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await h.settle(transcriber)
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
        #expect(try h.snapshot(folder) == before)
    }

    @Test func appStateTakesItAfterRelaunch() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        h.transport.enqueue(JobScript.job(id, "done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["after relaunch"]))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber(converter: FakeUploadConverter()))
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)/transcript",
                            "DELETE /v1/jobs/\(id.rawValue)"])
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.text) == ["after relaunch"])
    }

    @Test func untouchedMeetingIsNotStartedByAPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let iPhone = try h.iPhoneFLACMeeting()
        let before = try (h.snapshot(folder), h.snapshot(iPhone))
        await h.settle(h.transcriber(converter: FakeUploadConverter()))
        #expect(h.transport.requests.isEmpty)
        #expect(try h.snapshot(folder) == before.0)
        #expect(try h.snapshot(iPhone) == before.1)
    }

    // MARK: Taking and leaving

    @Test func stillRecordingCLIMeetingIsNotStarted() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.recordingCLIMeeting()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: folder.name)
        await transcriber.waitForIdle()
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
        #expect(!h.exists(folder, ".earmark.json"))
        let requested = await transcriber.isRequested(id: folder.name)
        #expect(!requested)
    }

    @Test func withdrawnMeetingIsNotStarted() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.configured = false
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: h.id(folder))
        let taken = await transcriber.isRequested(id: h.id(folder))
        #expect(taken)
        await transcriber.withdraw(id: h.id(folder))
        let withdrawn = await transcriber.isRequested(id: h.id(folder))
        #expect(!withdrawn)
        h.configured = true
        await h.settle(transcriber)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func requestSurvivesUntilEarmarkIsConfigured() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.configured = false
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: h.id(folder))
        #expect(h.transport.requests.isEmpty)
        h.configured = true
        h.scriptSingleDone()
        await h.settle(transcriber)
        #expect(h.exists(folder, "transcript.json"))
    }

    @Test func doneMeetingLeavesTheRequestSet() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.scriptSingleDone()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        #expect(h.exists(folder, "transcript.json"))
        await h.settle(transcriber)
        let requested = await transcriber.isRequested(id: h.id(folder))
        #expect(!requested)
    }

    @Test func requestStaysWhileTheJobStillRuns() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: h.id(folder))
        // POST, the job poll and the transcript each answer at once; the DELETE is held.
        let answers = [JobScript.accepted(id), JobScript.job(id, "done"), JobScript.transcript(id, texts: ["hi"])]
        for answer in answers {
            await gate.waitForRequest()
            gate.release(with: answer)
        }
        await gate.waitForRequest()
        #expect(gate.requests.last?.method == .delete)
        #expect(h.exists(folder, "transcript.json"))
        // A pass now sees the transcript while the job's last request is still out.
        await transcriber.runPass()
        let whileRunning = await transcriber.isRequested(id: h.id(folder))
        #expect(whileRunning)
        gate.release(with: JobScript.deleted(id))
        await transcriber.waitForIdle()
        await transcriber.runPass()
        let after = await transcriber.isRequested(id: h.id(folder))
        #expect(!after)
    }

    @Test func missingMeetingLeavesTheRequestSet() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: "business/2026-01-01_000000_gone")
        let requested = await transcriber.isRequested(id: "business/2026-01-01_000000_gone")
        #expect(!requested)
    }

    @Test func transcribeStartsAFailedMeetingOver() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.transport.enqueue(JobScript.error(413, "too large"))
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        let failed = try #require(h.statuses(of: folder).last)
        #expect(failed.canRetry)
        #expect(h.farState(folder)?.phase == .failed)

        h.scriptSingleDone()
        await take(h, transcriber, folder)
        #expect(h.calls.filter { $0 == "POST /v1/transcriptions" }.count == 2)
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func ignoredMeetingIsNotSent() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        try folder.markIgnored()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await take(h, transcriber, folder)
        #expect(h.transport.requests.isEmpty)
    }
}
