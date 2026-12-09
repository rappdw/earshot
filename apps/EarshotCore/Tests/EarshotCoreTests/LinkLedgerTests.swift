import Foundation
import Testing
import EarshotCore

struct LinkLedgerTests {
    private static let id1 = "6F1C2D8E-0A4B-4C5D-9E7F-112233445566"
    private static let id2 = "0a1b2c3d-4e5f-4a6b-8c7d-8e9f0a1b2c3d"
    private static let stamp = Date(timeIntervalSince1970: 1_796_720_400)   // 2026-12-08T09:00:00Z

    private func address(_ text: String) -> LinkAddress {
        guard case .success(let link) = LinkAddress.check(text) else { fatalError("bad test link") }
        return link
    }

    private func entry(_ id: String = id1, url: String = "https://youtu.be/k3Jx9Qp2LmA",
                       job: JobState? = nil, folder: String? = nil) -> LinkEntry {
        LinkEntry(id: id, link: address(url), addedAt: Self.stamp, context: .business,
                  initialPrompt: "Alex, earmark", language: "en",
                  job: job ?? JobState(key: "0123456789abcdef", phase: .waiting, jobID: LinkServer.jobID,
                                       startedAt: Self.stamp, submittedAt: Self.stamp.addingTimeInterval(1)),
                  folder: folder)
    }

    private func withLedger(_ body: (LinkLedger, URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(".earshot-links.json")
        try body(LinkLedger(fileURL: url), url)
    }

    private func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    // MARK: Format

    @Test func formatIsPinned() throws {
        try withLedger { ledger, url in
            try ledger.add(entry())
            #expect(text(url) == #"{"links":[{"added_at":"2026-12-08T09:00:00Z","context":"business","folder":null,"#
                    + #""id":"6F1C2D8E-0A4B-4C5D-9E7F-112233445566","initial_prompt":"Alex, earmark","#
                    + #""job":{"job_id":"9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90","key":"0123456789abcdef","#
                    + #""phase":"waiting","resubmits":0,"started_at":"2026-12-08T09:00:00Z","#
                    + #""submitted_at":"2026-12-08T09:00:01Z"},"language":"en","url":"https://youtu.be/k3Jx9Qp2LmA"}],"#
                    + #""schema":1}"#)
        }
    }

    @Test func roundTrip() throws {
        try withLedger { ledger, url in
            var full = entry(folder: "2026-12-08_100000_the-roadmap-explained")
            full.context = .personal
            let bare = LinkEntry(id: Self.id2, link: address("https://Example.org/a?b=c&d=%2F#f"),
                                 addedAt: Self.stamp.addingTimeInterval(5), context: nil, initialPrompt: nil,
                                 language: nil, job: JobState(key: "k1", phase: .submitting, startedAt: Self.stamp))
            try ledger.add(full)
            try ledger.add(bare)
            let fresh = try LinkLedger(fileURL: url).entries()
            #expect(fresh == [full, bare])
            #expect(text(url).contains("https://Example.org/a?b=c&d=%2F#f"))
            #expect(!text(url).contains("\\/"))
        }
    }

    @Test func addRefusesTheSameText() throws {
        try withLedger { ledger, _ in
            try ledger.add(entry())
            #expect(throws: LinkLedgerError.alreadyListed) { try ledger.add(entry(Self.id2)) }
            // a different text for the same video is a different link to the app
            try ledger.add(entry(Self.id2, url: "https://youtube.com/watch?v=k3Jx9Qp2LmA"))
            #expect(try ledger.entries().count == 2)
        }
    }

    @Test func updateAndRemove() throws {
        try withLedger { ledger, _ in
            try ledger.add(entry())
            try ledger.update(id: Self.id1) { $0.folder = "2026-12-08_100000_x" }
            #expect(try ledger.entries().first?.folder == "2026-12-08_100000_x")
            #expect(throws: LinkLedgerError.entryGone) { try ledger.update(id: Self.id2) { _ in } }
            #expect(try ledger.remove(id: Self.id2) == nil)
            #expect(try ledger.remove(id: Self.id1)?.id == Self.id1)
            #expect(try ledger.entries().isEmpty)
        }
    }

    // MARK: Reading

    @Test func missingAndNotJSONReadEmpty() throws {
        try withLedger { ledger, url in
            #expect(try ledger.entries().isEmpty)
            for garbage in ["", "not json", "[1,2]", "\u{0}\u{1}"] {
                try Data(garbage.utf8).write(to: url)
                #expect(try ledger.entries().isEmpty, Comment(rawValue: garbage))
            }
            // and a new entry replaces the garbage
            try ledger.add(entry())
            #expect(try ledger.entries().count == 1)
        }
    }

    @Test func notJSONIsLoggedOnce() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("l.json")
        try Data("garbage".utf8).write(to: url)
        let sink = MemoryLogSink()
        let ledger = LinkLedger(fileURL: url, logger: AppLogger(category: "links", sink: sink))
        _ = try ledger.entries()
        _ = try ledger.entries()
        #expect(sink.entries.map(\.message) == ["link ledger unreadable, starting empty"])
    }

    @Test func badEntriesAreDropped() throws {
        try withLedger { ledger, url in
            func item(id: String = Self.id1, url: String = "https://example.org/a", added: String = "2026-12-08T09:00:00Z",
                      job: String = #"{"key":"k","phase":"submitting","resubmits":0}"#, extra: String = "") -> String {
                #"{"id":"\#(id)","url":"\#(url)","added_at":"\#(added)","job":\#(job)\#(extra)}"#
            }
            let items = [
                item(),                                                        // good
                item(id: "not-a-uuid", url: "https://example.org/b"),
                item(id: "../x", url: "https://example.org/c"),
                item(id: "6F1C2D8E-0A4B-4C5D-9E7F-11223344556G", url: "https://example.org/d"),
                item(id: Self.id2, url: "ftp://example.org/e"),
                item(id: Self.id2, url: "https://example.org/f", added: "yesterday"),
                item(id: Self.id2, url: "https://example.org/g", job: #"{"key":"","phase":"submitting"}"#),
                item(id: Self.id2, url: "https://example.org/h", job: #"{"key":"k","phase":"waiting"}"#),
                item(id: Self.id1, url: "https://example.org/i"),              // same id as the good one
                item(id: Self.id2, url: "https://example.org/a"),              // same url as the good one
                item(id: "11111111-1111-4111-8111-111111111111", url: "https://example.org/j",
                     extra: #","context":"work","folder":"a/b""#),
                item(id: "22222222-2222-4222-8222-222222222222", url: "https://example.org/k",
                     extra: #","folder":"2026-12-08_100000_x","context":"personal""#),
                "5", #"{"id":5}"#,
            ]
            try ledger.writeRaw(#"{"links":[\#(items.joined(separator: ","))],"schema":1}"#, to: url)
            let read = try ledger.entries()
            #expect(read.map(\.link.text) == ["https://example.org/a", "https://example.org/j", "https://example.org/k"])
            #expect(read[1].context == nil && read[1].folder == nil)
            #expect(read[2].context == .personal && read[2].folder == "2026-12-08_100000_x")
        }
    }

    @Test func unreadableFileIsNeverWritten() throws {
        try withLedger { ledger, url in
            for content in [#"{"links":[],"schema":2}"#, #"{"links":{},"schema":1}"#, #"{"links":[]}"#] {
                try Data(content.utf8).write(to: url)
                #expect(throws: LinkLedgerError.unreadable) { try ledger.entries() }
                #expect(throws: LinkLedgerError.unreadable) { try ledger.add(entry()) }
                #expect(throws: LinkLedgerError.unreadable) { try ledger.update(id: Self.id1) { _ in } }
                #expect(throws: LinkLedgerError.unreadable) { try ledger.remove(id: Self.id1) }
                #expect(text(url) == content, "bytes unchanged")
            }
        }
    }

    @Test func fileThatCannotBeReadIsNeverWritten() throws {
        try withLedger { ledger, url in
            // a directory where the file should be: it exists and cannot be read
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            #expect(throws: LinkLedgerError.unreadable) { try ledger.entries() }
            #expect(throws: LinkLedgerError.unreadable) { try ledger.add(entry()) }
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        }
    }

    // MARK: Job store

    @Test func storeLoadSaveClear() throws {
        try withLedger { ledger, _ in
            let store = ledger.store(for: Self.id1)
            #expect(try store.load() == nil)
            try ledger.add(entry(job: JobState(key: "k", phase: .submitting, startedAt: Self.stamp)))
            #expect(try store.load()?.phase == .submitting)
            let waiting = JobState(key: "k", phase: .waiting, jobID: LinkServer.jobID, startedAt: Self.stamp,
                                   submittedAt: Self.stamp)
            try store.save(waiting)
            #expect(try store.load() == waiting)
            #expect(try ledger.entries().first?.job == waiting)
            try store.clear()
            #expect(try ledger.entries().isEmpty)
            try store.clear()   // no error when it is gone
            #expect(try store.load() == nil)
        }
    }

    @Test func saveOfAGoneEntryThrowsAndSendsNothing() async throws {
        let h = try LinkHarness(); defer { h.cleanup() }
        let removed = try h.writeEntry(phase: .submitting)
        try h.ledger.remove(id: removed.id)
        let runner = JobRunner(spec: removed.spec, client: TestEnv.client(h.transport), clock: h.clock,
                               store: h.ledger.store(for: removed.id))
        let error = await TestEnv.thrown { try await runner.run() }
        #expect(error as? LinkLedgerError == .entryGone)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func duplicateJobRemovesTheLaterEntry() throws {
        try withLedger { ledger, _ in
            let waiting = JobState(key: "k", phase: .waiting, jobID: LinkServer.jobID, startedAt: Self.stamp,
                                   submittedAt: Self.stamp)
            try ledger.add(entry(Self.id1, url: "https://youtu.be/aaaaaaaaaaa", job: waiting))
            try ledger.add(entry(Self.id2, url: "https://youtube.com/watch?v=aaaaaaaaaaa",
                                 job: JobState(key: "k2", phase: .submitting, startedAt: Self.stamp)))
            let store = ledger.store(for: Self.id2)
            var other = waiting
            other.key = "k2"
            #expect(throws: LinkLedgerError.duplicateJob) { try store.save(other) }
            #expect(try ledger.entries().map(\.id) == [Self.id1])
            // saving the job of the entry that holds it is no duplicate
            try ledger.store(for: Self.id1).save(waiting)
        }
    }
}

extension LinkLedger {
    /// Writes bytes to the ledger's file as a test fixture.
    fileprivate func writeRaw(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }
}
