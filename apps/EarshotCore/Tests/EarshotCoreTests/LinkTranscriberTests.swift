import Foundation
import Testing
import EarshotCore

struct LinkTranscriberTests {
    private static let dayFolder = "2026-11-28_100000_the-roadmap-explained"   // FakeClock start, in Berlin

    /// Adds the link with earmark answering "running" and the clock refusing to
    /// sleep, so the job is accepted and polled once and the task then ends,
    /// as a kill would end it. The entry is left `waiting` with a job id.
    private func parked(_ h: LinkHarness, _ transcriber: LinkTranscriber,
                         _ text: String = LinkHarness.youtube) async throws -> LinkRow {
        h.server.jobs = [LinkServer.jobView("running")]
        h.clock.failNextSleep(with: CancellationError())
        let row = try await h.addAndWait(transcriber, text)
        h.server.jobs = [LinkServer.jobView("done")]
        return row
    }

    private func entry(_ h: LinkHarness) throws -> LinkEntry? { try h.ledger.entries().first }

    private func meetingJSON(_ h: LinkHarness, _ name: String) throws -> MeetingRecord {
        try #require(try h.folder(name).readRecord())
    }

    // MARK: Following a job

    @Test func statusesFollowTheJob() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.jobs = [LinkServer.jobView("queued"), LinkServer.jobView("running"), LinkServer.jobView("done")]
        let transcriber = h.transcriber()
        let result = await transcriber.add(LinkHarness.youtube)
        let row = try result.get()
        #expect(row.title == "youtu.be")
        #expect(row.status == .sending)
        await transcriber.waitForIdle()
        #expect(h.statuses(of: row.id) == [.sending, .waiting, .transcribing])
        #expect(await transcriber.rows().isEmpty)
        #expect(h.rowHistory.last?.isEmpty == true)
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.ledgerJSON() == #"{"links":[],"schema":1}"#)
        let job = "/v1/jobs/\(LinkServer.jobID.rawValue)"
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/links", "GET \(job)", "GET \(job)", "GET \(job)",
                            "GET \(job)", "GET \(job)/transcript", "DELETE \(job)"])
        #expect(!(await transcriber.hasWork))
        #expect(h.filesChanged == [Self.dayFolder])
    }

    @Test func rowShowsTheHostAndTimeAdded() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        h.server.jobs = [LinkServer.jobView("running")]
        h.clock.failNextSleep(with: CancellationError())
        _ = try await h.addAndWait(transcriber, "https://Podcasts.Apple.com/us/podcast/x/id1?i=2")
        h.clock.advance(by: 60)
        h.server.post = JobScript.accepted(JobScript.otherID)
        h.clock.failNextSleep(with: CancellationError())   // the first link is polled again
        h.clock.failNextSleep(with: CancellationError())
        _ = try await h.addAndWait(transcriber, "https://media.example.org/talk.mp3")
        let rows = await transcriber.rows()
        #expect(rows.map(\.title) == ["media.example.org", "podcasts.apple.com"])
        #expect(rows[1].addedAt == FakeClock.defaultStart)
    }

    @Test func relaunchResumesAWaitingJob() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        try h.writeEntry(phase: .waiting, jobID: LinkServer.jobID)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.count("POST /v1/links") == 0)
        #expect(h.count("GET /v1/whoami") == 0)
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
        #expect(h.ledgerJSON() == #"{"links":[],"schema":1}"#)
    }

    @Test func relaunchSendsALinkWaitingToBeSent() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let entry = try h.writeEntry(phase: .submitting)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(try meetingJSON(h, Self.dayFolder).sourceURL == entry.link.text)
    }

    @Test func unreachableWaitsAndTheNextPassSends() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        for _ in 0..<3 { h.transport.enqueue(failure: URLError(.notConnectedToInternet)) }
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        #expect(h.statuses(of: row.id).last == .waitingForEarmark(.unreachable))
        #expect(try entry(h)?.job.phase == .submitting)
        #expect(h.posts.isEmpty && h.meetingFolders().isEmpty)
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(h.meetingFolders() == [Self.dayFolder])
    }

    @Test func tokenRejectionWaitsAndKeepsTheEntry() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.whoamiOverride = JobScript.error(401, "missing or invalid API token")
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        #expect(h.statuses(of: row.id).last == .waitingForEarmark(.tokenRejected))
        #expect(try entry(h) != nil)
        h.server.whoamiOverride = nil
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
    }

    @Test func lostAfterThreeResubmitsFails() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.jobs = [JobScript.error(404, "job not found")]
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        #expect(h.posts.count == 4)   // the first send and three resubmits
        #expect(h.statuses(of: row.id).last == .failed(.lost))
        #expect(await transcriber.rows().first?.status.text == "earmark lost the job several times.")
        #expect(try entry(h)?.job.phase == .failed)
        #expect(h.meetingFolders().isEmpty)
    }

    @Test func doneMeetingRowShowsDone() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        _ = try await h.addAndWait(h.transcriber())
        let statuses = Locked<[TranscriptionStatus]>([])
        let phoneTransport = FakeTransport()
        let uploads = FakeBackgroundUploads(stagingDirectory: h.dir.appendingPathComponent("Uploads"))
        let phone = PhoneTranscriber(environment: PhoneTranscriberEnvironment(
            root: h.root, stagingDirectory: h.dir.appendingPathComponent("Uploads"), clock: h.clock,
            timeZone: LinkHarness.berlin, policy: JobRunnerPolicy(), logger: AppLogger(category: "t", sink: h.sink),
            uploads: uploads,
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: phoneTransport) },
            settings: { EarshotSettings() }, notify: { _ in }, tokenRejected: {},
            statusChanged: { name, status in if name == Self.dayFolder { statuses.append(status) } }))
        await phone.runPass()
        await phone.waitForIdle()
        #expect(statuses.value.last == .done)
        #expect(phoneTransport.requests.isEmpty)
        #expect(uploads.started.isEmpty)
    }

    // MARK: The same link

    @Test func addingTheSameLinkTwiceIsRefused() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await parked(h, transcriber)
        let again = await transcriber.add(LinkHarness.youtube)
        #expect(again == .failure(.alreadyListed))
        let padded = await transcriber.add("  \(LinkHarness.youtube)\n")
        #expect(padded == .failure(.alreadyListed))
        await transcriber.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(try h.ledger.entries().count == 1)
    }

    @Test func waitingEntryIsPolledNotResubmitted() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await parked(h, transcriber)
        #expect(h.posts.count == 1)
        for _ in 0..<2 {
            h.server.jobs = [LinkServer.jobView("running")]
            h.clock.failNextSleep(with: CancellationError())
            await transcriber.runPass()
            await transcriber.waitForIdle()
        }
        // a relaunch: a new transcriber over the same ledger
        let relaunched = h.transcriber()
        h.clock.failNextSleep(with: CancellationError())
        await relaunched.runPass()
        await relaunched.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(h.count("GET /v1/whoami") == 1)
        h.server.jobs = [LinkServer.jobView("done")]
        await relaunched.runPass()
        await relaunched.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(h.meetingFolders() == [Self.dayFolder])
    }

    @Test func sameJobIdFromTwoEntriesMakesOneMeeting() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await parked(h, transcriber, "https://youtu.be/k3Jx9Qp2LmA")
        // earmark's dedupe: another form of the same video gets the same job
        h.server.jobs = [LinkServer.jobView("running")]
        h.clock.failNextSleep(with: CancellationError())   // the first entry is polled again
        let second = try await h.addAndWait(transcriber, "https://www.youtube.com/watch?v=k3Jx9Qp2LmA")
        #expect(h.posts.count == 2)
        #expect(try h.ledger.entries().count == 1)
        #expect(!(await transcriber.rows().contains { $0.id == second.id }))
        #expect(h.sink.entries.map(\.message).contains("link merged with another"))
        h.server.jobs = [LinkServer.jobView("done")]
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
        #expect(try h.ledger.entries().isEmpty)
    }

    @Test func changedGlossaryDoesNotRestartAWaitingJob() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await parked(h, transcriber)
        let before = try entry(h)
        h.settings.glossary = "Alex, earmark"
        h.settings.language = "de"
        h.server.jobs = [LinkServer.jobView("running")]
        h.clock.failNextSleep(with: CancellationError())
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.posts.count == 1)
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 0)
        #expect(try entry(h) == before)
    }

    // MARK: Refusals

    @Test func refusalIsShownAndNothingElseHappens() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let text = "This links to a whole show. Share a single episode instead."
        h.server.post = JobScript.error(422, text)
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        #expect(h.statuses(of: row.id).last == .failed(.earmark(detail: text)))
        #expect(await transcriber.rows().first?.status.text == text)
        #expect(await transcriber.rows().first?.status.canRetry == true)
        // later passes show it and send nothing
        let requests = h.transport.requests.count
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.transport.requests.count == requests)
        #expect(h.sink.entries.map(\.message).contains("link refused"))
        #expect(h.meetingFolders().isEmpty)
    }

    @Test func nullErrorShowsTheFixedFallback() async throws {
        for status in ["failed", "skipped"] {
            let h = try LinkHarness(); defer { h.cleanup() }
            h.server.jobs = [LinkServer.jobView(status, error: nil)]
            let row = try await h.addAndWait(h.transcriber())
            #expect(h.statuses(of: row.id).last == .failed(.earmark(detail: status)))
            #expect(await h.transcriber().rows().first?.status.text == "earmark could not transcribe this link.")
            #expect(h.meetingFolders().isEmpty, "a skipped link is a failure, never an empty transcript")
            // the failed job was deleted on earmark
            #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
        }
    }

    @Test func oldEarmarkFailsOnceAndSendsNothingAgain() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.version = "1.4"
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        #expect(h.statuses(of: row.id).last == .failed(.unsupported))
        #expect(await transcriber.rows().first?.status.text == LinksUnsupportedError.message)
        #expect(h.calls == ["GET /v1/whoami"])
        await transcriber.runPass()
        await transcriber.waitForIdle()
        let relaunched = h.transcriber()
        await relaunched.runPass()
        await relaunched.waitForIdle()
        #expect(h.calls == ["GET /v1/whoami"])
        #expect(await relaunched.rows().first?.status.text == LinksUnsupportedError.message)
        // Retry asks again
        await relaunched.retry(id: row.id)
        await relaunched.waitForIdle()
        #expect(h.calls == ["GET /v1/whoami", "GET /v1/whoami"])
        h.server.version = "1.5"
        await relaunched.retry(id: row.id)
        await relaunched.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.sink.entries.map(\.message).contains("links unsupported by earmark"))
    }

    @Test func postNotFoundOnAnOlderServerIsUnsupportedToo() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.post = .json(404, #"{"detail":"Not Found"}"#)
        let row = try await h.addAndWait(h.transcriber())
        #expect(h.statuses(of: row.id).last == .failed(.unsupported))
        #expect(h.posts.count == 1)
    }

    @Test func heldFailureWaitsForRetry() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await parked(h, transcriber)
        h.server.jobs = [JobScript.error(500, "boom")]
        await transcriber.runPass()
        await transcriber.waitForIdle()
        let id = try #require(try entry(h)).id
        let shown = TranscriptionProblem.earmarkError(status: 500, detail: "boom").message
        #expect(await transcriber.rows().first?.status.text == shown)
        let requests = h.transport.requests.count
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.transport.requests.count == requests)
        h.server.jobs = [LinkServer.jobView("done")]
        await transcriber.retry(id: id)
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
    }

    @Test func retryUsesTheGlossaryNow() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.post = JobScript.error(422, "That is not a valid link. Share a podcast episode, a YouTube video or a link to an audio file.")
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        let first = try #require(try entry(h))
        h.settings.glossary = "Alex, earmark"
        h.settings.language = "EN"
        h.server.post = JobScript.accepted(LinkServer.jobID)
        await transcriber.retry(id: row.id)
        await transcriber.waitForIdle()
        let body = try #require(h.posts.last?.body)
        let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["initial_prompt"] as? String == "Alex, earmark")
        #expect(object["language"] as? String == "en")
        #expect(h.posts.count == 2)
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(first.job.key != RequestKey.link(url: first.link.text, prompt: "Alex, earmark", language: "en"))
    }

    @Test func retryKeepsTheIdAddedTimeAndContext() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.settings.defaultContext = .personal
        h.server.post = JobScript.error(422, "no")
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        let before = try #require(try entry(h))
        h.settings.defaultContext = .business
        h.clock.advance(by: 3600)
        h.server.post = JobScript.error(422, "still no")
        await transcriber.retry(id: row.id)
        await transcriber.waitForIdle()
        let after = try #require(try entry(h))
        #expect(after.id == before.id && after.link == before.link)
        #expect(after.addedAt == before.addedAt && after.context == .personal)
        #expect(after.job.startedAt != before.job.startedAt)
        #expect(await transcriber.rows().first?.status.text == "still no")
    }

    // MARK: Adding

    @Test func invalidInputIsRefusedWithNothingWritten() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        #expect(await transcriber.add("") == .failure(.invalid(.empty)))
        #expect(await transcriber.add("youtu.be/x") == .failure(.invalid(.notHTTP)))
        #expect(await transcriber.add("https://") == .failure(.invalid(.notALink)))
        #expect(h.transport.requests.isEmpty)
        #expect(h.ledgerJSON() == nil)
    }

    @Test func notSetUpAndUnknownLanguageAreRefused() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        h.configured = false
        #expect(await transcriber.add(LinkHarness.youtube) == .failure(.notSetUp))
        h.configured = true
        h.settings.language = "xx"
        #expect(await transcriber.add(LinkHarness.youtube) == .failure(.unknownLanguage))
        #expect(h.transport.requests.isEmpty)
        #expect(h.ledgerJSON() == nil)
    }

    @Test func unreadableLedgerRefusesTheLinkAndIsNotWritten() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let content = #"{"links":[],"schema":7}"#
        try h.writeLedger(content)
        let transcriber = h.transcriber()
        #expect(await transcriber.add(LinkHarness.youtube) == .failure(.couldNotSave))
        await transcriber.runPass()
        #expect(h.ledgerJSON() == content)
        #expect(h.transport.requests.isEmpty)
        #expect(h.sink.entries.map(\.message).contains("link ledger cannot be read yet"))
    }

    @Test func sentLinkIsExactlyWhatWasGiven() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let text = "HTTPS://Example.ORG/A%2Fb?x=1&y=%E2%82%AC#Frag"
        _ = try await h.addAndWait(h.transcriber(), "  \(text) \n")
        let body = try #require(h.posts.first?.body)
        #expect(try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])["url"] as? String == text)
        #expect(try meetingJSON(h, h.meetingFolders()[0]).sourceURL == text)
    }

    // MARK: The meeting

    @Test func meetingHoldsTitleSourceContextAndTime() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.settings.defaultContext = .personal
        _ = try await h.addAndWait(h.transcriber())
        let record = try meetingJSON(h, Self.dayFolder)
        #expect(record.title == "The roadmap, explained")
        #expect(record.mode == .link && record.context == .personal)
        #expect(record.sourceURL == LinkHarness.youtube)
        #expect(record.json["source"]?.stringValue == "youtube")
        #expect(record.durationSeconds == 9)
        #expect(record.startedAt == FakeClock.defaultStart)
        let folder = h.folder(Self.dayFolder)
        #expect(folder.audio(.far) == nil)
        #expect(try folder.readTranscript()?.segments.map(\.speaker) == ["SPEAKER", "SPEAKER"])
        #expect(h.protectedFolders.map(\.lastPathComponent).allSatisfy { $0.hasPrefix(".link-") })
        #expect(h.protectedFolders.count == 1)
    }

    @Test func contextIsTheSettingsDefaultMappedForThePhone() async throws {
        for (setting, expected) in [(MeetingContext.business, MeetingContext.business), (.personal, .personal),
                                    (nil, .business)] as [(MeetingContext?, MeetingContext)] {
            let h = try LinkHarness(); defer { h.cleanup() }
            h.settings.defaultContext = setting
            _ = try await h.addAndWait(h.transcriber())
            #expect(try meetingJSON(h, Self.dayFolder).context == expected)
        }
    }

    @Test func entryWithoutContextTakesTheSettingsWhenMade() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.settings.defaultContext = .personal
        let written = try h.writeEntry(phase: .waiting, jobID: LinkServer.jobID)
        try h.ledger.update(id: written.id) { $0.context = nil }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(try meetingJSON(h, Self.dayFolder).context == .personal)
    }

    @Test func noTitleUsesTheHost() async throws {
        for title in [nil, "", "  ", "\u{202E}\n"] as [String?] {
            let h = try LinkHarness(); defer { h.cleanup() }
            h.server.jobs = [LinkServer.jobView("done", title: title)]
            _ = try await h.addAndWait(h.transcriber())
            let name = try #require(h.meetingFolders().first)
            #expect(try meetingJSON(h, name).title == "youtu.be")
            #expect(name == "2026-11-28_100000_youtube")
        }
    }

    @Test func hostileTitleIsCleanedToOneLine() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.jobs = [LinkServer.jobView("done", title: "../A\u{202E}B\nC <b>x</b>\u{2028}[l](http://e.example)")]
        _ = try await h.addAndWait(h.transcriber())
        let name = try #require(h.meetingFolders().first)
        #expect(h.meetingFolders().count == 1 && !name.contains("/") && !name.contains("."))
        #expect(try meetingJSON(h, name).title == "../AB C <b>x</b> [l](http://e.example)")
        let md = try String(contentsOf: h.folder(name).fileURL("transcript.md"), encoding: .utf8)
        #expect(md.hasPrefix("# Transcript - ../AB C <b>x</b> [l](http://e.example)\n"))
    }

    @Test func unsafeSourceIsNeverStored() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.jobs = [LinkServer.jobView("done", source: "<b>x</b>")]
        _ = try await h.addAndWait(h.transcriber())
        #expect(try meetingJSON(h, Self.dayFolder).json["source"]?.isNull == true)
    }

    @Test func sameNameTakesTheNextOne() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await h.addAndWait(transcriber, "https://youtu.be/aaaaaaaaaaa")
        _ = try await h.addAndWait(transcriber, "https://youtu.be/bbbbbbbbbbb")
        #expect(h.meetingFolders() == [Self.dayFolder, Self.dayFolder + "-2"])
        #expect(try meetingJSON(h, Self.dayFolder).sourceURL == "https://youtu.be/aaaaaaaaaaa")
        #expect(try meetingJSON(h, Self.dayFolder + "-2").sourceURL == "https://youtu.be/bbbbbbbbbbb")
    }

    @Test func nameTakenDuringTheRenameTakesTheNextOne() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let root = h.root
        h.onProtect = { _ in
            // another folder appears under the chosen name after it was chosen
            let url = root.appendingPathComponent(Self.dayFolder)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            }
        }
        _ = try await h.addAndWait(h.transcriber())
        #expect(h.meetingFolders() == [Self.dayFolder, Self.dayFolder + "-2"])
        #expect(try meetingJSON(h, Self.dayFolder + "-2").mode == .link)
        #expect(h.filesChanged == [Self.dayFolder + "-2"])
        #expect(h.hiddenNames().filter { $0.hasPrefix(".link-") }.isEmpty)
    }

    // MARK: A kill at any point makes exactly one meeting

    @Test func killBeforeFolderIsSavedMakesOneMeeting() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        try h.writeEntry(phase: .done, jobID: LinkServer.jobID)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        // a second pass finds nothing left to do
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
    }

    @Test func killAfterFolderIsSavedBeforeRename() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let written = try h.writeEntry(phase: .done, jobID: LinkServer.jobID, folder: Self.dayFolder)
        // the staging folder was half written when the app died
        let staging = h.root.appendingPathComponent(".link-" + written.id)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: staging.appendingPathComponent("meeting.json"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(try meetingJSON(h, Self.dayFolder).mode == .link)
        #expect(h.hiddenNames().filter { $0.hasPrefix(".link-") }.isEmpty)
        #expect(try h.ledger.entries().isEmpty)
    }

    @Test func killAfterRenameBeforeDelete() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let written = try h.writeEntry(phase: .done, jobID: LinkServer.jobID, folder: Self.dayFolder)
        // the meeting was renamed into place with an earlier time of making
        let result = try LinkMeetingFixture.result()
        let earlier = MeetingRecord.newLink(title: "The roadmap, explained", link: written.link, source: "youtube",
                                            context: .business, addedAt: written.addedAt,
                                            madeAt: written.addedAt.addingTimeInterval(-5), durationSeconds: 9.8,
                                            timeZone: LinkHarness.berlin)
        _ = try LinkMeeting.write(id: written.id, name: Self.dayFolder, record: earlier,
                                  transcript: LinkMeetingFixture.transcript(result), root: h.root, protect: { _ in })
        let before = try Data(contentsOf: h.folder(Self.dayFolder).fileURL("meeting.json"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(try Data(contentsOf: h.folder(Self.dayFolder).fileURL("meeting.json")) == before)
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
        #expect(try h.ledger.entries().isEmpty)
    }

    @Test func killAfterDeletingWasSaved() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        // the app dies at the DELETE: the meeting is made, the entry says deleting
        h.server.deleteFailure = CancellationError()
        let first = h.transcriber()
        _ = try await h.addAndWait(first)
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(try entry(h)?.job.phase == .deleting)
        #expect(try entry(h)?.folder == Self.dayFolder)
        // relaunch
        h.server.deleteFailure = nil
        let second = h.transcriber()
        await second.runPass()
        await second.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(try h.ledger.entries().isEmpty)
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 2)
        #expect(h.posts.count == 1)
    }

    @Test func leftoverStagingIsSweptOrReplaced() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let orphan = h.root.appendingPathComponent(".link-11111111-1111-4111-8111-111111111111")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        let written = try h.writeEntry(phase: .done, jobID: LinkServer.jobID)
        let own = h.root.appendingPathComponent(".link-" + written.id)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: own.appendingPathComponent("stale.txt"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.hiddenNames().filter { $0.hasPrefix(".link-") }.isEmpty)
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(!FileManager.default.fileExists(atPath: h.folder(Self.dayFolder).fileURL("stale.txt").path))
    }

    @Test func meetingThatCannotBeMadeIsRetriedByTheNextPass() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        struct Refused: Error {}
        let transcriber = h.transcriber()
        h.onProtect = { _ in }
        // make the root unwritable for the folder by putting a file where the staging folder goes
        let written = try h.writeEntry(phase: .done, jobID: LinkServer.jobID)
        let blocker = h.root.appendingPathComponent(".link-" + written.id)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        // protectFolder failing is the portable way to fail the write
        let failing = LinkTranscriber(environment: LinkTranscriberEnvironment(
            root: h.root, clock: h.clock, timeZone: LinkHarness.berlin, logger: AppLogger(category: "links", sink: h.sink),
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: h.transport) },
            settings: { EarshotSettings() }, notify: { _ in }, rowsChanged: { _ in },
            protectFolder: { _ in throw Refused() }))
        await failing.runPass()
        await failing.waitForIdle()
        #expect(h.meetingFolders().isEmpty)
        #expect(try entry(h)?.job.phase == .done)
        #expect(await failing.rows().first?.status == .failed(.couldNotSave))
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 0)
        #expect(h.sink.entries.map(\.message).contains("link meeting could not be made"))
        // the next pass, with a working folder, makes it
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
    }

    // MARK: The order of the steps (DESIGN 4.17)

    @Test func entryIsSavedBeforeTheLinkIsSent() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let seen = Locked<[JobPhase]>([])
        let ledger = h.ledger
        h.server.onRequest = { request in
            guard request.url.path == "/v1/links" else { return }
            seen.append(contentsOf: ((try? ledger.entries()) ?? []).map(\.job.phase))
        }
        _ = try await h.addAndWait(h.transcriber())
        #expect(seen.value == [.submitting])
    }

    @Test func folderNameIsSavedBeforeTheRenameAndTheMeetingBeforeTheDelete() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        struct AtRename: Equatable { var savedFolder: String?; var staging: Bool; var targetExists: Bool }
        let atRename = Locked<[AtRename]>([])
        struct AtDelete: Equatable { var meeting: Bool; var phase: JobPhase?; var staging: Bool }
        let atDelete = Locked<[AtDelete]>([])
        let root = h.root, ledger = h.ledger, name = Self.dayFolder
        h.onProtect = { staging in
            let fm = FileManager.default
            atRename.append(AtRename(savedFolder: ((try? ledger.entries()) ?? []).first?.folder,
                                     staging: fm.fileExists(atPath: staging.path),
                                     targetExists: fm.fileExists(atPath: root.appendingPathComponent(name).path)))
        }
        h.server.onRequest = { request in
            guard request.method == .delete else { return }
            let record = try? MeetingFolder(url: root.appendingPathComponent(name)).readRecord()
            let hidden = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
                .contains { $0.hasPrefix(".link-") }
            atDelete.append(AtDelete(meeting: record?.isLink == true,
                                     phase: ((try? ledger.entries()) ?? []).first?.job.phase, staging: hidden))
        }
        _ = try await h.addAndWait(h.transcriber())
        #expect(atRename.value == [AtRename(savedFolder: Self.dayFolder, staging: true, targetExists: false)])
        #expect(atDelete.value == [AtDelete(meeting: true, phase: .deleting, staging: false)])
    }

    // MARK: Remove

    @Test func removeWhileWaitingQueuesTheJob() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        let row = try await parked(h, transcriber)
        h.server.delete = JobScript.error(409, "the job is still running")
        #expect(await transcriber.remove(id: row.id))
        #expect(try h.ledger.entries().isEmpty)
        #expect(await h.queue.pending() == [LinkServer.jobID])
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
        #expect(await transcriber.rows().isEmpty)
        #expect(h.sink.entries.map(\.message).contains("link removed"))
    }

    @Test func removeDeletesTheJobOnEarmark() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        let row = try await parked(h, transcriber)
        #expect(await transcriber.remove(id: row.id))
        #expect(await h.queue.pending().isEmpty)
        #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 1)
    }

    @Test func removeWhileSendingStopsTheTask() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let gated = GatedTransport()
        let transcriber = h.transcriber(transport: gated)
        let result = await transcriber.add(LinkHarness.youtube)
        let row = try result.get()
        await gated.waitForRequest()
        #expect(await transcriber.hasWork)
        #expect(await transcriber.remove(id: row.id))
        #expect(!(await transcriber.hasWork))
        #expect(try h.ledger.entries().isEmpty)
        #expect(gated.requests.map(\.url.path) == ["/v1/whoami"])
        #expect(await transcriber.rows().isEmpty)
    }

    @Test func removeOfAFailedEntry() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.post = JobScript.error(422, "This YouTube link has no valid video id.")
        let transcriber = h.transcriber()
        let row = try await h.addAndWait(transcriber)
        let requests = h.transport.requests.count
        #expect(await transcriber.remove(id: row.id))
        #expect(try h.ledger.entries().isEmpty)
        #expect(h.transport.requests.count == requests)   // no job, no DELETE
        // and the same link can be added again
        h.server.post = JobScript.accepted(LinkServer.jobID)
        _ = try await h.addAndWait(transcriber)
        #expect(h.meetingFolders() == [Self.dayFolder])
    }

    @Test func removeUnknownIdReturnsFalse() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        #expect(await transcriber.remove(id: "6F1C2D8E-0A4B-4C5D-9E7F-112233445566") == false)
    }

    @Test func removeSweepsItsStagingFolder() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        let row = try await parked(h, transcriber)
        let staging = h.root.appendingPathComponent(".link-" + row.id)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        #expect(await transcriber.remove(id: row.id))
        #expect(!FileManager.default.fileExists(atPath: staging.path))
    }

    // MARK: Warming, notices, logs

    @Test func warmsOnSubmitAndOnTranscript() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        _ = try await h.addAndWait(h.transcriber())
        #expect(h.warms.triggers == [.submit, .transcript])
        #expect(h.events == ["warm.submit", "files", "notice", "warm.transcript"])
    }

    @Test func noSubmitWarmForAResumedPoll() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        try h.writeEntry(phase: .waiting, jobID: LinkServer.jobID)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.warms.triggers == [.transcript])
    }

    @Test func noWarmWhenRefusedOrUnsupported() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.post = JobScript.error(422, "no")
        _ = try await h.addAndWait(h.transcriber())
        let old = try LinkHarness(); defer { old.cleanup() }
        old.server.version = "1.4"
        _ = try await old.addAndWait(old.transcriber())
        #expect(h.warms.triggers.isEmpty && old.warms.triggers.isEmpty)
        #expect(h.notices.isEmpty && old.notices.isEmpty)
    }

    @Test func warmNeverDelaysAnything() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let gate = AsyncGate()
        let started = Locked<[SummaryWarmTrigger]>([])
        let transcriber = LinkTranscriber(environment: LinkTranscriberEnvironment(
            root: h.root, clock: h.clock, timeZone: LinkHarness.berlin, logger: AppLogger(category: "links", sink: h.sink),
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: h.transport) },
            settings: { EarshotSettings() }, notify: { _ in }, rowsChanged: { _ in },
            warmSummaryModel: { trigger in
                started.append(trigger)
                Task { await gate.wait() }   // a warm call that never answers
            }))
        _ = try await h.addAndWait(transcriber)
        #expect(started.value == [.submit, .transcript])
        #expect(h.meetingFolders() == [Self.dayFolder])
        #expect(!(await transcriber.hasWork))
        await gate.open()
    }

    @Test func noticeIsFixedText() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let written = try h.writeEntry(phase: .waiting, jobID: LinkServer.jobID)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(LinkReadyNotice.title == "Transcript ready")
        #expect(LinkReadyNotice.body == "A link has been transcribed. Open SoundMargin to read it.")
        let notice = try #require(h.notices.first)
        #expect(h.notices.count == 1)
        #expect(notice.identifier == "earshot.link." + written.job.key)
        #expect(!notice.identifier.contains("youtu") && !notice.identifier.contains("roadmap"))
        #expect(notice == LinkReadyNotice(requestKey: written.job.key))
    }

    @Test func onlyEarmarkIsContacted() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await h.addAndWait(transcriber)
        _ = try await h.addAndWait(transcriber, "https://media.example.org/episodes/talk-42.mp3")
        #expect(h.transport.requests.count > 6)
        #expect(h.transport.requests.allSatisfy { $0.url.host == "earmark.example.invalid" })
        #expect(h.transport.requests.allSatisfy { !$0.url.absoluteString.contains("youtu") })
    }

    @Test func logsHoldNoLinkHostOrTitle() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        _ = try await h.addAndWait(transcriber)                                          // add, send, make
        h.server.post = JobScript.error(422, "This links to a whole show. Share a single episode instead.")
        let refused = try await h.addAndWait(transcriber, "https://show.example.org/one?x=secret")
        h.server.version = "1.4"
        let old = try await h.addAndWait(transcriber, "https://other.example.org/two")
        h.server.version = "1.5"
        h.server.jobs = [JobScript.error(404, "gone")]
        h.server.post = JobScript.accepted(LinkServer.jobID)
        _ = try await h.addAndWait(transcriber, "https://third.example.org/three")      // lost
        _ = await transcriber.remove(id: refused.id)
        _ = await transcriber.remove(id: old.id)
        let lines = h.sink.entries.map(\.message)
        #expect(lines.count > 6)
        for line in lines {
            for secret in ["youtu", "youtube", "example.org", "roadmap", "secret", "k3Jx9", TestEnv.tokenText, "http"] {
                #expect(!line.contains(secret), Comment(rawValue: "\(line) holds \(secret)"))
            }
        }
        #expect(h.sink.entries.allSatisfy { $0.category == "links" })
    }
}

/// Holds waiters until opened.
actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}
