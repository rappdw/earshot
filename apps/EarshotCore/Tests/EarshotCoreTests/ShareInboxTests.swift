import Foundation
import Testing
import EarshotCore

struct ShareInboxTests {
    private static let early = "2026-11-28T09:00:00Z"
    private static let late = "2026-11-28T09:05:00Z"

    private func sink() -> (MemoryLogSink, AppLogger) {
        let sink = MemoryLogSink()
        return (sink, AppLogger(category: "test", sink: sink))
    }

    private func handoff(id: String = UUID().uuidString, job: JobID? = nil) throws -> ShareHandoff {
        guard case .success(let link) = LinkAddress.check(LinkHarness.youtube) else { throw CocoaError(.fileReadCorruptFile) }
        return ShareHandoff(id: id, link: link, sharedAt: FakeClock().now(), initialPrompt: nil, language: nil, jobID: job)
    }

    @Test func folderPathIsPinned() {
        let container = URL(fileURLWithPath: "/tmp/group", isDirectory: true)
        #expect(ShareInbox.folder(inGroupContainer: container).path == "/tmp/group/Library/Application Support/Shares")
    }

    @Test func prepareCreatesIntermediateFoldersAndProtects() throws {
        let files = try ShareFiles(createFolder: false); defer { files.cleanup() }
        let protect = ShareProtectLog()
        #expect(!files.inbox.exists)
        try files.inbox.prepare(protect: protect.closure)
        #expect(files.inbox.exists)
        try files.inbox.prepare(protect: protect.closure)   // again: nothing to make, still protected
        #expect(protect.calls == [files.folder, files.folder])
    }

    @Test func saveAndPrepareProtectTheFolder() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let protect = ShareProtectLog()
        try files.inbox.save(try handoff(), protect: protect.closure)
        #expect(protect.calls == [files.folder])
        try files.inbox.prepare(protect: protect.closure)
        #expect(protect.calls == [files.folder, files.folder])
    }

    @Test func protectFailureFailsTheSave() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let protect = ShareProtectLog()
        protect.setFailing(true)
        #expect(throws: ShareProtectLog.Refused.self) { try files.inbox.save(try handoff(), protect: protect.closure) }
        #expect(files.inboxNames().isEmpty)
    }

    @Test func saveRefusesAMissingFolder() throws {
        let files = try ShareFiles(createFolder: false); defer { files.cleanup() }
        #expect(throws: ShareInboxError.missing) { try files.inbox.save(try handoff(), protect: { _ in }) }
        #expect(!FileManager.default.fileExists(atPath: files.folder.path))
        #expect(!FileManager.default.fileExists(atPath: files.container.appendingPathComponent("Library").path))
    }

    @Test func saveReplacesTheSameId() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let id = UUID().uuidString
        try files.inbox.save(try handoff(id: id), protect: { _ in })
        let job = JobID("9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90")!
        try files.inbox.save(try handoff(id: id, job: job), protect: { _ in })
        #expect(files.inboxNames() == [id + ".json"])
        let all = files.inbox.collect(logger: nil)
        #expect(all.count == 1)
        #expect(all.first?.jobID == job)
    }

    @Test func saveRefusesAnIdThatIsNotAFileName() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        #expect(throws: (any Error).self) { try files.inbox.save(try handoff(id: "../escape"), protect: { _ in }) }
        #expect(files.inboxNames().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: files.container.appendingPathComponent("Library/Application Support/escape.json").path))
    }

    @Test func discardRemovesTheFile() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let id = try files.writeHandoff()
        files.inbox.discard(id: id)
        #expect(files.inboxNames().isEmpty)
    }

    @Test func discardOfAMissingFileIsQuiet() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        files.inbox.discard(id: UUID().uuidString)
        files.inbox.discard(id: "not an id")
        let missing = try ShareFiles(createFolder: false); defer { missing.cleanup() }
        missing.inbox.discard(id: UUID().uuidString)
        #expect(files.inboxNames().isEmpty)
    }

    @Test func collectOfAMissingFolderIsEmpty() throws {
        let files = try ShareFiles(createFolder: false); defer { files.cleanup() }
        let (log, logger) = sink()
        #expect(files.inbox.collect(logger: logger).isEmpty)
        #expect(log.entries.isEmpty)
        #expect(!files.inbox.exists)
    }

    @Test func collectSkipsAndRemovesDotfiles() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let id = try files.writeHandoff()
        try files.write("{}", named: ".\(UUID().uuidString).json.tmp-\(UUID().uuidString)")
        try files.write("x", named: ".hidden")
        let (log, logger) = sink()
        let found = files.inbox.collect(logger: logger)
        #expect(found.map(\.id) == [id])
        #expect(files.inboxNames() == [id + ".json"])
        #expect(log.entries.map(\.message) == ["shared link files unreadable, removed 2"])
    }

    @Test func collectRemovesUnreadable() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let good = try files.writeHandoff()
        try files.write("not json", named: UUID().uuidString + ".json")
        // a valid handoff under another file's name: its stem is not its id
        try files.writeHandoff(id: UUID().uuidString, name: UUID().uuidString + ".json")
        // over 64 KiB: a valid handoff whose prompt is too long
        let bigID = UUID().uuidString
        try files.writeHandoff(id: bigID, prompt: String(repeating: "a", count: ShareInbox.maxFileBytes + 10))
        // schema 2
        let otherID = UUID().uuidString
        try files.write(#"{"id":"\#(otherID)","initial_prompt":null,"job_id":null,"language":null,"schema":2,"shared_at":"2026-11-28T09:00:00Z","url":"https://youtu.be/x"}"#,
                        named: otherID + ".json")
        // names that are none of its business stay
        try files.write("note", named: "notes.txt")
        let (log, logger) = sink()
        let found = files.inbox.collect(logger: logger)
        #expect(found.map(\.id) == [good])
        #expect(files.inboxNames() == ["notes.txt", good + ".json"].sorted())
        #expect(log.entries.map(\.message) == ["shared link files unreadable, removed 4"])
        // nothing left to remove: no log line
        let (quiet, quietLogger) = sink()
        #expect(files.inbox.collect(logger: quietLogger).map(\.id) == [good])
        #expect(quiet.entries.isEmpty)
    }

    @Test func collectOrdersOldestFirst() throws {
        let files = try ShareFiles(); defer { files.cleanup() }
        let late = try files.writeHandoff(id: "00000000-0000-4000-8000-000000000001", sharedAt: Self.late)
        let tieB = try files.writeHandoff(id: "00000000-0000-4000-8000-0000000000bb", sharedAt: Self.early)
        let tieA = try files.writeHandoff(id: "00000000-0000-4000-8000-0000000000aa", sharedAt: Self.early)
        let early = try files.writeHandoff(id: "ffffffff-0000-4000-8000-000000000000", sharedAt: "2026-11-28T08:00:00Z")
        #expect(files.inbox.collect(logger: nil).map(\.id) == [early, tieA, tieB, late])
    }
}
