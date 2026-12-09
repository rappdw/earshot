import Foundation
import Testing
import EarshotCore

/// The import at the start of a link pass, over a temp meetings folder, a temp App Group
/// folder and a scripted earmark.
struct ShareImportTests {
    private static let early = "2026-11-28T09:00:00Z"
    private static let late = "2026-11-28T09:05:00Z"
    private static let jobPath = "/v1/jobs/" + LinkServer.jobID.rawValue
    private static let otherPath = "/v1/jobs/" + JobScript.otherID.rawValue

    struct Offline: Error {}

    private func rig() throws -> (LinkHarness, ShareFiles) {
        (try LinkHarness(), try ShareFiles())
    }

    private func cleanup(_ h: LinkHarness, _ files: ShareFiles) {
        h.cleanup()
        files.cleanup()
    }

    /// One pass with the inbox, then every task it started.
    @discardableResult
    private func pass(_ h: LinkHarness, _ files: ShareFiles, transcriber: LinkTranscriber? = nil) async -> LinkTranscriber {
        let transcriber = transcriber ?? h.transcriber(shareInbox: files.inbox)
        await transcriber.runPass()
        await transcriber.waitForIdle()
        return transcriber
    }

    private func entries(_ h: LinkHarness) throws -> [LinkEntry] { try h.ledger.entries() }

    // MARK: Following and sending

    @Test func jobHandoffIsFollowedNotSent() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try files.writeHandoff(jobID: LinkServer.jobID.rawValue)
        await pass(h, files)
        #expect(h.posts.isEmpty, "the extension's job is followed, never sent again")
        #expect(h.count("GET /v1/whoami") == 0)
        #expect(h.meetingFolders().count == 1)
        #expect(h.count("DELETE " + Self.jobPath) == 1)
        #expect(files.inboxNames().isEmpty)
        #expect(try entries(h).isEmpty)
    }

    @Test func savedLinkIsSentByTheApp() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try files.writeHandoff(prompt: "Alex, earmark", language: "en")
        await pass(h, files)
        #expect(h.calls.first == "GET /v1/whoami")
        #expect(h.posts.count == 1)
        let sent = try #require(h.posts.first?.body)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body["url"] as? String == LinkHarness.youtube)
        #expect(body["initial_prompt"] as? String == "Alex, earmark")
        #expect(body["language"] as? String == "en")
        #expect(h.meetingFolders().count == 1)
        #expect(files.inboxNames().isEmpty)
        #expect(try entries(h).isEmpty)
    }

    @Test func importedRefusalIsShownAsTheRowText() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.server.post = JobScript.error(422, "This is a channel page.")
        let id = try files.writeHandoff()
        let transcriber = await pass(h, files)
        let row = try #require(await transcriber.rows().first)
        #expect(row.id == id)
        #expect(row.status.text == "This is a channel page.")
        #expect(files.inboxNames().isEmpty)
    }

    // MARK: One item

    @Test func sharedTwiceGivesOneItem() async throws {
        for jobFirst in [false, true] {
            let (h, files) = try rig(); defer { cleanup(h, files) }
            let job = LinkServer.jobID.rawValue
            try files.writeHandoff(sharedAt: Self.early, jobID: jobFirst ? job : nil)
            try files.writeHandoff(sharedAt: Self.late, jobID: jobFirst ? nil : job)
            await pass(h, files)
            #expect(h.meetingFolders().count == 1, Comment(rawValue: "job first: \(jobFirst)"))
            #expect(h.posts.count == 0, "at most one POST; here the job is adopted or never needed")
            #expect(files.inboxNames().isEmpty)
            #expect(try entries(h).isEmpty)
            #expect(h.count("DELETE " + Self.jobPath) == 1)
        }
    }

    @Test func sharedTwiceSameJobOtherText() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let job = LinkServer.jobID.rawValue
        try files.writeHandoff(url: LinkHarness.youtube + "?si=aaa", sharedAt: Self.early, jobID: job)
        try files.writeHandoff(url: LinkHarness.youtube + "?si=bbb", sharedAt: Self.late, jobID: job)
        await pass(h, files)
        #expect(h.meetingFolders().count == 1)
        #expect(h.posts.isEmpty)
        #expect(files.inboxNames().isEmpty)
        #expect(h.count("DELETE " + Self.jobPath) == 1, "the one job is deleted once")
    }

    @Test func shareThenAddLinkIsRefused() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.server.post = JobScript.error(422, "This is a channel page.")   // a refusal stays in the list
        try files.writeHandoff()
        let transcriber = await pass(h, files)
        #expect(try entries(h).count == 1)
        let again = await transcriber.add(LinkHarness.youtube)
        #expect(again == .failure(.alreadyListed))
        #expect(h.posts.count == 1)
    }

    @Test func addLinkThenShareIsMerged() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.server.deleteFailure = Offline()   // the deletions stay queued, where the test can see them
        try h.writeEntry(phase: .waiting, jobID: LinkServer.jobID)
        try files.writeHandoff(sharedAt: Self.early, jobID: LinkServer.jobID.rawValue)
        try files.writeHandoff(sharedAt: Self.late, jobID: JobScript.otherID.rawValue)
        await pass(h, files)
        #expect(files.inboxNames().isEmpty)
        #expect(h.posts.isEmpty)
        #expect(h.meetingFolders().count == 1)
        // the first file named the job the entry follows: nothing was queued for it
        // the second named another job: it was never followed, so it is deleted
        #expect(h.count("DELETE " + Self.otherPath) == 1)
        #expect(await h.queue.pending().contains(JobScript.otherID))
    }

    @Test func sharedAfterItIsAMeetingIsDropped() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let old = h.root.appendingPathComponent("2026-11-27_100000_old", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data(#"{"title":"Old","mode":"link","source_url":"\#(LinkHarness.youtube)"}"#.utf8)
            .write(to: old.appendingPathComponent("meeting.json"))
        try files.writeHandoff(jobID: JobScript.otherID.rawValue)
        await pass(h, files)
        #expect(h.meetingFolders() == ["2026-11-27_100000_old"])
        #expect(try entries(h).isEmpty)
        #expect(h.posts.isEmpty)
        #expect(files.inboxNames().isEmpty)
        #expect(h.count("DELETE " + Self.otherPath) == 1)
    }

    @Test func aFolderThatIsNotALinkMeetingDoesNotBlockTheImport() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let recorded = h.root.appendingPathComponent("2026-11-27_100000_weekly", isDirectory: true)
        try FileManager.default.createDirectory(at: recorded, withIntermediateDirectories: true)
        try Data(#"{"title":"Weekly","mode":"in-person","source_url":"\#(LinkHarness.youtube)"}"#.utf8)
            .write(to: recorded.appendingPathComponent("meeting.json"))
        try files.writeHandoff(jobID: LinkServer.jobID.rawValue)
        await pass(h, files)
        #expect(h.meetingFolders().count == 2, "the link became a meeting beside the recording")
    }

    @Test func waitingToSendEntryAdoptsTheJob() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try h.writeEntry(phase: .submitting)
        try files.writeHandoff(jobID: LinkServer.jobID.rawValue)
        await pass(h, files)
        #expect(h.posts.isEmpty)
        #expect(h.count("GET /v1/whoami") == 0)
        #expect(h.meetingFolders().count == 1)
        #expect(files.inboxNames().isEmpty)
        #expect(try entries(h).isEmpty)
    }

    @Test func runningEntryLeavesTheFileForLater() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let gated = GatedTransport()
        let running = try h.writeEntry(phase: .submitting)
        let first = h.transcriber(transport: gated, shareInbox: files.inbox)
        await first.runPass()
        await gated.waitForRequest()   // the entry's own send is under way
        try files.writeHandoff(jobID: LinkServer.jobID.rawValue)
        await first.runPass()
        #expect(files.inboxNames().count == 1, "the file waits while the entry is being sent")
        #expect(try entries(h).map(\.id) == [running.id])
        // the app is closed and opened again: the entry is gone, the file is imported
        #expect(await first.remove(id: running.id))
        #expect(files.inboxNames().count == 1)
        await pass(h, files)
        #expect(files.inboxNames().isEmpty)
        #expect(h.meetingFolders().count == 1)
        #expect(h.posts.isEmpty)
    }

    @Test func otherOptionsDropAndDelete() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.settings = EarshotSettings(language: "de")
        try h.writeEntry(phase: .submitting)
        try files.writeHandoff(jobID: JobScript.otherID.rawValue, language: "en")
        await pass(h, files)
        #expect(files.inboxNames().isEmpty)
        #expect(h.count("DELETE " + Self.otherPath) == 1)
        #expect(h.posts.count == 1, "the entry sends its own request")
        #expect(h.meetingFolders().count == 1)
    }

    // MARK: Idempotence

    @Test func fileLeftAfterAddIsDroppedNextPass() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.server.post = JobScript.error(422, "This is a channel page.")
        let id = try files.writeHandoff()
        let transcriber = await pass(h, files)
        #expect(try entries(h).count == 1)
        try files.writeHandoff(id: id)   // the app was killed before it removed the file
        await pass(h, files, transcriber: transcriber)
        #expect(files.inboxNames().isEmpty)
        #expect(try entries(h).map(\.id) == [id])
        #expect(h.posts.count == 1)
    }

    @Test func unreadableLedgerLeavesEveryFile() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let text = #"{"schema": 2, "links": []}"#
        try h.writeLedger(text)
        let a = try files.writeHandoff(sharedAt: Self.early)
        let b = try files.writeHandoff(url: "https://example.invalid/two", sharedAt: Self.late)
        await pass(h, files)
        #expect(files.inboxNames() == [a + ".json", b + ".json"].sorted())
        #expect(h.ledgerJSON() == text)
        #expect(h.calls.isEmpty)
    }

    @Test func notSetUpLeavesFilesAlone() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.configured = false
        let id = try files.writeHandoff(jobID: LinkServer.jobID.rawValue)
        await pass(h, files)
        #expect(files.inboxNames() == [id + ".json"])
        #expect(h.calls.isEmpty)
        #expect(!h.protectedFolders.contains(files.folder))
        #expect(h.ledgerJSON() == nil)
    }

    @Test func passPreparesAndProtectsTheFolder() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let files = try ShareFiles(createFolder: false); defer { files.cleanup() }
        #expect(!files.inbox.exists)
        await pass(h, files)
        #expect(files.inbox.exists, "the app makes the folder the extension needs")
        #expect(h.protectedFolders.contains(files.folder))
        let before = h.protectedFolders.filter { $0 == files.folder }.count
        await pass(h, files)
        #expect(h.protectedFolders.filter { $0 == files.folder }.count == before + 1, "protected again on every pass")
    }

    @Test func unreadableFilesAreRemovedByThePass() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try files.write("not json", named: UUID().uuidString + ".json")
        try files.write("{}", named: ".leftover")
        await pass(h, files)
        #expect(files.inboxNames().isEmpty)
        #expect(h.sink.entries.map(\.message).contains("shared link files unreadable, removed 2"))
    }

    // MARK: Facts and logs

    @Test func entryTakesTheHandoffsFacts() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.settings = EarshotSettings(defaultContext: .personal)
        h.server.post = JobScript.error(422, "This is a channel page.")
        let id = try files.writeHandoff(sharedAt: "2026-11-27T08:15:30Z", prompt: "Alex, earmark", language: "en")
        await pass(h, files)
        let entry = try #require(try entries(h).first)
        let sharedAt = try #require(ISO8601DateFormatter().date(from: "2026-11-27T08:15:30Z"))
        #expect(entry.id == id)
        #expect(entry.addedAt == sharedAt)
        #expect(entry.initialPrompt == "Alex, earmark")
        #expect(entry.language == "en")
        #expect(entry.context == .personal)
        #expect(entry.folder == nil)
        guard case .success(let link) = LinkAddress.check(LinkHarness.youtube) else { Issue.record("link"); return }
        let key = try LinkJob(link: link, options: LinkOptions(initialPrompt: "Alex, earmark", language: "en")).requestKey()
        #expect(entry.job.key == key)
        #expect(entry.link == link)
    }

    @Test func importLogsHoldNoLink() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try files.writeHandoff(sharedAt: Self.early, jobID: LinkServer.jobID.rawValue)
        try files.writeHandoff(sharedAt: Self.late)
        await pass(h, files)
        let lines = h.sink.entries.map(\.message)
        #expect(lines.contains("shared links imported 1"))
        #expect(lines.contains("shared links merged 1"))
        for line in lines {
            for word in ["youtu.be", "k3Jx9Qp2LmA", "https://", "example.invalid", LinkServer.jobID.rawValue] {
                #expect(!line.contains(word), Comment(rawValue: line))
            }
        }
    }

    @Test func noLinesWhenThereIsNothingToImport() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        await pass(h, files)
        #expect(!h.sink.entries.map(\.message).contains { $0.hasPrefix("shared links") })
    }
}

extension ShareImportTests {
    private static let si1 = LinkHarness.youtube + "?si=aaaa"
    private static let si2 = LinkHarness.youtube + "?si=bbbb"

    @Test func sharedTwiceWithOtherSiGivesOneItem() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        h.server.deleteFailure = Offline()
        try h.writeEntry(Self.si1, phase: .waiting, jobID: LinkServer.jobID)
        try files.writeHandoff(url: Self.si2, jobID: JobScript.otherID.rawValue)
        await pass(h, files)
        #expect(files.inboxNames().isEmpty)
        #expect(h.posts.isEmpty)
        #expect(h.meetingFolders().count == 1)
        #expect(h.count("DELETE " + Self.otherPath) == 1)
        #expect(await h.queue.pending().contains(JobScript.otherID))
    }

    @Test func sharedAgainInAnotherFormAfterItIsAMeetingIsDropped() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        let old = h.root.appendingPathComponent("2026-11-27_100000_old", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data(#"{"title":"Old","mode":"link","source_url":"\#(Self.si1)"}"#.utf8)
            .write(to: old.appendingPathComponent("meeting.json"))
        try files.writeHandoff(url: "https://www.youtube.com/watch?v=k3Jx9Qp2LmA&si=bbbb",
                               jobID: JobScript.otherID.rawValue)
        await pass(h, files)
        #expect(h.meetingFolders() == ["2026-11-27_100000_old"])
        #expect(try entries(h).isEmpty)
        #expect(h.posts.isEmpty)
        #expect(files.inboxNames().isEmpty)
        #expect(h.count("DELETE " + Self.otherPath) == 1)
    }

    @Test func otherSiWaitingToSendAdoptsTheJob() async throws {
        let (h, files) = try rig(); defer { cleanup(h, files) }
        try h.writeEntry(Self.si1, phase: .submitting)
        try files.writeHandoff(url: Self.si2, jobID: LinkServer.jobID.rawValue)
        await pass(h, files)
        #expect(h.posts.isEmpty)
        #expect(h.count("GET /v1/whoami") == 0)
        #expect(h.meetingFolders().count == 1)
        #expect(h.count("DELETE " + Self.jobPath) == 1, "the adopted job is followed, then deleted once")
        #expect(files.inboxNames().isEmpty)
    }
}
