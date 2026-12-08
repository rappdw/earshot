import Foundation
import Testing
import EarshotCore

struct MacTranscriberTranscribeAgainTests {
    private let id = TestEnv.jobID

    private func run(_ h: MacTranscriberHarness, _ transcriber: MacTranscriber? = nil) async {
        await h.settle(transcriber ?? h.transcriber())
    }

    // MARK: The route

    @Test func requestSendsTheMixAndReplaces() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let old = try (json: Data(contentsOf: folder.fileURL("transcript.json")),
                       md: Data(contentsOf: folder.fileURL("transcript.md")))
        let before = h.listing(folder)
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(id.rawValue)",
                            "GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        #expect(try h.partText("harmonize", ofRequestAt: post) == "false")
        let near = try #require(try h.parts(ofRequestAt: post).first { $0.name == "near" })
        #expect(near.filename == "near.wav")
        #expect(WAVBytes(near.body)?.sampleRate == 16_000)
        #expect(h.isFromMix(folder))
        #expect(h.bytes(folder, "earlier-transcript.json") == old.json)
        #expect(h.bytes(folder, "earlier-transcript.md") == old.md)
        #expect(h.bytes(folder, "transcript.json") != old.json)
        #expect(h.bytes(folder, "transcript.md") != old.md)
        let document = try #require(try folder.readTranscript())
        #expect(h.bytes(folder, "transcript.md") == Data(document.markdown(folderName: folder.name).utf8))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.listing(folder) == (before + ["earlier-transcript.json", "earlier-transcript.md"]).sorted())
        #expect(h.lastItem(folder)?.status == .done)
    }

    @Test func cliCallIsTakenThroughTheRequestFile() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        try h.oldCallTranscript(folder)
        try h.requestTranscribeAgain(folder)
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        let wavs = try ["near_me.wav", "far_remote.wav"].map { try Data(contentsOf: folder.fileURL($0)) }
        // A fresh transcriber, and no transcribe(id:) call.
        await run(h, h.transcriber(converter: FakeUploadConverter(), callAudio: FakeCallAudio()))
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.isFromMix(folder))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(try ["near_me.wav", "far_remote.wav"].map { try Data(contentsOf: folder.fileURL($0)) } == wavs)
    }

    @Test func statusesUntilDone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        h.answerEveryCall()
        await run(h)
        let statuses = h.statuses(of: folder)
        #expect(statuses.first == .uploading(percent: nil))
        #expect(statuses.last == .done)
        #expect(statuses.dropLast().allSatisfy { $0 != .done })
        #expect(statuses.contains(.waiting) || statuses.contains(.transcribing))
        #expect(!statuses.contains { if case .failed = $0 { return true } else { return false } })
    }

    @Test func ignoredMeetingIsStillTranscribed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data().write(to: folder.fileURL(".earshot-ignore"))
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        #expect(h.isFromMix(folder))
        #expect(h.exists(folder, ".earshot-ignore"))
    }

    @Test func transcribedCallWithoutRequestIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let before = h.bytes(folder, "transcript.json")
        await run(h)
        #expect(h.calls.isEmpty)
        #expect(h.bytes(folder, "transcript.json") == before)
        #expect(h.keptNames(folder).isEmpty)
    }

    // MARK: Failure

    @Test func failedJobKeepsTheOldTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let json = h.bytes(folder, "transcript.json")
        let md = h.bytes(folder, "transcript.md")
        try h.requestTranscribeAgain(folder)
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(CallScript.job(id, "failed", error: "model crashed"))
        h.transport.enqueue(JobScript.deleted(id))
        let transcriber = h.transcriber()
        await run(h, transcriber)
        #expect(h.bytes(folder, "transcript.json") == json)
        #expect(h.bytes(folder, "transcript.md") == md)
        #expect(h.exists(folder, ".earshot-transcribe-again"))
        guard case .failed? = h.statuses(of: folder).last else {
            Issue.record("expected a failure, got \(String(describing: h.statuses(of: folder).last))")
            return
        }
        // Retry replaces.
        try h.scriptCallDone()
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.isFromMix(folder))
        #expect(h.bytes(folder, "earlier-transcript.json") == json)
        #expect(h.keptNames(folder) == ["earlier-transcript.json", "earlier-transcript.md"])
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
    }

    @Test func couldNotKeepFailsBeforeReplacing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        for n in 1...MeetingFolder.keptTranscriptLimit {
            try Data("other \(n)".utf8).write(to: folder.fileURL(MeetingFolder.keptTranscriptJSONName(n)))
        }
        let json = h.bytes(folder, "transcript.json")
        let md = h.bytes(folder, "transcript.md")
        try folder.markTranscribeAgain()
        try h.scriptCallDone()
        await run(h)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(h.bytes(folder, "transcript.json") == json)
        #expect(h.bytes(folder, "transcript.md") == md)
        #expect(h.exists(folder, ".earshot-transcribe-again"))
    }

    @Test func changedBeforeReplaceIsKeptThenReplacedOnRetry() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let original = try #require(h.bytes(folder, "transcript.json"))
        let changed = original + Data(" ".utf8)
        try h.requestTranscribeAgain(folder)
        let url = folder.fileURL("transcript.json")
        let counter = CallCounter()
        h.writeHook = { step in
            if step == .beforeReplace, counter.bump("hook") == 1 { try? changed.write(to: url) }
        }
        h.answerEveryCall()
        let transcriber = h.transcriber()
        await run(h, transcriber)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(h.bytes(folder, "transcript.json") == changed)
        #expect(h.exists(folder, ".earshot-transcribe-again"))
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.isFromMix(folder))
        #expect(h.bytes(folder, "earlier-transcript.json") == original)
        #expect(h.bytes(folder, "earlier-transcript-2.json") == changed)
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
    }

    // MARK: Notes, title, notices

    @Test func notesKeptAndRecorded() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(notes: "## Summary\n- Budget agreed\n")
        let notes = h.bytes(folder, "notes.md")
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        #expect(h.bytes(folder, "notes.md") == notes)
        let record = try #require(h.bytes(folder, ".earshot-earlier-notes"))
        let notesBytes = try #require(notes)
        #expect(String(decoding: record, as: UTF8.self) == PortableSHA256.hexDigest(notesBytes) + "\n")
        let transcript = try folder.readTranscript()
        #expect(folder.summaryIsFromEarlierTranscript(transcript))
    }

    @Test func noNotesWritesNoRecord() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        #expect(!h.exists(folder, ".earshot-earlier-notes"))
    }

    @Test func titleComesFromMeetingJSONNow() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(title: "Old title")
        try h.requestTranscribeAgain(folder)
        var record = try #require(try folder.readRecord())
        record.setTitle("Renamed while waiting")
        try folder.writeRecord(record)
        try h.scriptCallDone()
        await run(h)
        #expect(try folder.readTranscript()?.title == "Renamed while waiting")
        let kept = try TranscriptDocument(data: try #require(h.bytes(folder, "earlier-transcript.json")))
        #expect(kept.title != "Renamed while waiting")
    }

    // MARK: Notices and logs

    @Test func noNoticeForTranscribeAgain() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let again = try h.oldCall(title: "Again")
        try h.requestTranscribeAgain(again)
        h.answerEveryCall()
        let transcriber = h.transcriber()
        await run(h, transcriber)
        #expect(h.isFromMix(again))
        #expect(h.notices.isEmpty)
        try h.callMeeting(title: "Ordinary")
        await run(h, transcriber)
        #expect(h.notices.count == 1)
    }

    @Test func logsCarryNoWordsOrNames() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(title: "Zebra Quarterly Review")
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        let lines = h.sink.entries.map(\.message)
        #expect(lines.contains("transcript replaced from the mix"))
        let words = ["Zebra", "Quarterly", "Review", folder.name, "earlier-transcript", "Alex", "hello", "budget"]
        for line in lines {
            for word in words { #expect(!line.localizedCaseInsensitiveContains(word), "\(line)") }
        }
        let allowed: Set<String> = [
            "transcript replaced from the mix", "a transcribe-again request was dropped",
            "transcript.md rewritten after transcribing again", "could not clear a transcribe-again request",
        ]
        let ours = lines.filter { $0.contains("transcribe") || $0.contains("replaced") || $0.contains("rewritten") }
        #expect(ours.allSatisfy { allowed.contains($0) })
    }

    @Test func onlyEarmarkIsReached() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await run(h)
        #expect(!h.transport.requests.isEmpty)
        let configured = TestEnv.endpoint.baseURL
        for request in h.transport.requests {
            #expect(request.url.scheme == configured.scheme)
            #expect(request.url.host == configured.host)
            #expect(request.url.port == configured.port)
        }
        let walker = try #require(FileManager.default.enumerator(atPath: h.dir.path))
        for case let path as String in walker {
            #expect(path == "Meetings" || path.hasPrefix("Meetings/") || path == "AppSupport"
                    || path.hasPrefix("AppSupport/Transcription"), "\(path)")
        }
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: h.staging.path)) ?? []
        #expect(staged.isEmpty)
    }

    // MARK: Not a call

    @Test func inPersonRequestIsDropped() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.oldCallTranscript(folder)
        let json = h.bytes(folder, "transcript.json")
        try folder.markTranscribeAgain()
        await run(h)
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.bytes(folder, "transcript.json") == json)
        #expect(h.calls.isEmpty)
        #expect(h.keptNames(folder).isEmpty)
        #expect(h.sink.entries.map(\.message).contains("a transcribe-again request was dropped"))
    }

    @Test func requestWithoutATranscriptIsAnOrdinaryPendingCall() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        try folder.markTranscribeAgain()
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        await run(h, h.transcriber(converter: FakeUploadConverter(), callAudio: FakeCallAudio()))
        #expect(h.isFromMix(folder))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.keptNames(folder).isEmpty)
        #expect(h.notices.count == 1)
    }

    // MARK: One at a time

    @Test func oneJobAtATime() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folders = try (0..<3).map { try h.oldCall(title: "Call \($0)") }
        for folder in folders { try h.requestTranscribeAgain(folder) }
        let hold = HoldFirstTransport(rest: h.transport)
        h.overrideTransport = hold
        for _ in 0..<3 {
            h.transport.enqueue(JobScript.accepted(id))
            h.transport.enqueue(CallScript.job(id, "done"))
            h.transport.enqueue(try CallScript.transcript(id))
            h.transport.enqueue(JobScript.deleted(id))
            h.transport.enqueue(CallScript.whoami("1.3"))
        }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await hold.gate.waitForRequest()
        // One job holds the gate; the other two wait.
        let latest = Dictionary(grouping: h.items, by: \.id).compactMapValues { $0.last?.status }
        #expect(latest.values.filter { $0 == .waiting }.count == 2)
        #expect(latest.values.filter { $0 == .uploading(percent: nil) }.count == 1)
        #expect(h.calls.isEmpty)
        hold.gate.release(with: CallScript.whoami("1.3"))
        await transcriber.waitForIdle()
        for folder in folders { #expect(h.isFromMix(folder)) }
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 3)
        // Each POST follows the previous job's DELETE.
        var open = 0
        for call in h.calls {
            if call == "POST /v1/calls" { open += 1; #expect(open == 1) }
            if call.hasPrefix("DELETE") { open -= 1 }
        }
        #expect(open == 0)
        #expect(h.notices.isEmpty)
    }

    @Test func retryWhileAnotherRunsIsKept() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let running = try h.oldCall(title: "Running")
        let failed = try h.oldCall(title: "Failed")
        try h.requestTranscribeAgain(running)
        try h.requestTranscribeAgain(failed)
        try h.save(failed, slot: "call", key: try h.callKey(failed), phase: .failed,
                   failure: JobFailure(reason: .failed, detail: "earlier failure"))
        let hold = HoldFirstTransport(rest: h.transport)
        h.overrideTransport = hold
        for _ in 0..<2 {
            h.transport.enqueue(JobScript.accepted(id))
            h.transport.enqueue(CallScript.job(id, "done"))
            h.transport.enqueue(try CallScript.transcript(id))
            h.transport.enqueue(JobScript.deleted(id))
            h.transport.enqueue(CallScript.whoami("1.3"))
        }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await hold.gate.waitForRequest()
        // The failed meeting shows its failure; Retry while the other job runs shows Waiting and is kept.
        await transcriber.retry(id: h.id(failed))
        #expect(h.statuses(of: failed).last == .waiting)
        hold.gate.release(with: CallScript.whoami("1.3"))
        await transcriber.waitForIdle()
        #expect(h.isFromMix(running))
        #expect(h.isFromMix(failed))
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 2)
    }

    @Test func unreachableDoesNotWalkTheQueue() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folders = try (0..<2).map { try h.oldCall(title: "Call \($0)") }
        for folder in folders { try h.requestTranscribeAgain(folder) }
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let waiting = folders.filter { h.statuses(of: $0).last == .waitingForEarmark(.unreachable) }
        let queued = folders.filter { h.statuses(of: $0).last == .waiting }
        #expect(waiting.count == 1)
        #expect(queued.count == 1)
        // One attempt series: only the meeting that ran sent anything.
        let first = h.calls.count
        #expect(first >= 1 && first <= 3)
        #expect(h.calls.allSatisfy { $0 == "GET /v1/whoami" || $0 == "POST /v1/calls" })
        for folder in folders { #expect(!h.isFromMix(folder)) }
    }
}
