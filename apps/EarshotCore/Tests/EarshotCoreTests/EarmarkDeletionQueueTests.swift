import Foundation
import Testing
import EarshotCore

struct EarmarkDeletionQueueTests {
    private let a = TestEnv.jobID
    private let b = JobScript.otherID

    private final class Setup: @unchecked Sendable {
        let dir: URL
        let file: URL
        let transport = FakeTransport()
        let clock = FakeClock()
        let sink = MemoryLogSink()
        let queue: EarmarkDeletionQueue

        init() throws {
            dir = try RepoFiles.temporaryDirectory()
            file = dir.appendingPathComponent(".earmark-deletions.json")
            queue = EarmarkDeletionQueue(fileURL: file, clock: clock, logger: AppLogger(category: "test", sink: sink))
        }

        func cleanup() { try? FileManager.default.removeItem(at: dir) }
        var client: EarmarkClient { TestEnv.client(transport) }
        var text: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }
    }

    @Test func addPersistsAndDedupes() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a])
        try await s.queue.add([a, b, a])
        #expect(await s.queue.pending() == [a, b])
        let stamp = "2026-11-28T09:00:00Z"
        #expect(s.text == #"{"jobs":[{"job_id":"\#(a.rawValue)","queued_at":"\#(stamp)"},"#
                + #"{"job_id":"\#(b.rawValue)","queued_at":"\#(stamp)"}]}"#)
    }

    @Test func addUsesWholeSeconds() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        s.clock.set(now: Date(timeIntervalSince1970: 1_795_856_400.9))
        try await s.queue.add([a])
        #expect(s.text.contains("2026-11-28T09:00:00Z"))
    }

    @Test func addThrowsWhenFileCannotBeWritten() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try FileManager.default.createDirectory(at: s.file, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: s.file.appendingPathComponent("keep"))
        await #expect(throws: (any Error).self) { try await s.queue.add([a]) }
    }

    @Test func drainRemovesDeletedAndGone() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        let c = JobID("c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1")!
        try await s.queue.add([a, b, c])
        s.transport.enqueue(JobScript.deleted(a))
        s.transport.enqueue(JobScript.error(404, "no such job"))
        s.transport.enqueue(JobScript.error(410, "purged"))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 3, kept: 0, dropped: 0, stopped: false))
        #expect(await s.queue.pending().isEmpty)
        #expect(s.calls.count == 3)
    }

    @Test(arguments: [(202, ""), (204, "")])
    func drainTreatsAcceptedAnswersAsDeleted(status: Int, body: String) async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a])
        s.transport.enqueue(status: status, body: Data(body.utf8))
        let report = await s.queue.drain(using: s.client)
        #expect(report.deleted == 1)
        #expect(await s.queue.pending().isEmpty)
    }

    @Test func drainKeepsActiveJob() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a, b])
        s.transport.enqueue(JobScript.error(409, "job is running"))
        s.transport.enqueue(JobScript.deleted(b))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 1, kept: 1, dropped: 0, stopped: false))
        #expect(await s.queue.pending() == [a])
        #expect(s.calls == ["DELETE /v1/jobs/\(a.rawValue)", "DELETE /v1/jobs/\(b.rawValue)"])
    }

    @Test func drainStopsWhenUnreachable() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a, b])
        s.transport.enqueue(failure: URLError(.notConnectedToInternet))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 2, dropped: 0, stopped: true))
        #expect(s.calls.count == 1)
        #expect(await s.queue.pending() == [a, b])
    }

    @Test func drainStopsOnTransientStatus() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a, b])
        s.transport.enqueue(JobScript.error(503, "busy"))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 2, dropped: 0, stopped: true))
        #expect(s.calls.count == 1)
    }

    @Test func drainStopsAtTokenRejection() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a, b])
        s.transport.enqueue(JobScript.error(401, "bad token"))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 2, dropped: 0, stopped: true))
        #expect(s.calls.count == 1)
    }

    @Test func oldUnresolvedEntryIsDropped() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a, b])
        let day: TimeInterval = 86_400

        s.clock.advance(by: 30 * day - 3600)   // 29 days 23 hours
        s.transport.enqueue(JobScript.error(409, "job is running"))
        s.transport.enqueue(JobScript.error(409, "job is running"))
        var report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 2, dropped: 0, stopped: false))

        s.clock.advance(by: 3600)              // exactly 30 days
        s.transport.enqueue(JobScript.error(409, "job is running"))
        s.transport.enqueue(JobScript.error(409, "job is running"))
        report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 0, dropped: 2, stopped: false))
        #expect(await s.queue.pending().isEmpty)
    }

    @Test func oldEntryWithNoResponseIsKept() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try await s.queue.add([a])
        s.clock.advance(by: 31 * 86_400)
        s.transport.enqueue(failure: URLError(.notConnectedToInternet))
        let report = await s.queue.drain(using: s.client)
        #expect(report == DeletionDrainReport(deleted: 0, kept: 1, dropped: 0, stopped: true))
    }

    @Test func addDuringDrainIsKept() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        let gate = GatedTransport()
        let client = EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate)
        try await s.queue.add([a])
        let queue = s.queue
        let draining = Task { await queue.drain(using: client) }
        await gate.waitForRequest()
        try await s.queue.add([b])
        gate.release(with: JobScript.deleted(a))
        let report = await draining.value
        #expect(report.deleted == 1)
        #expect(await s.queue.pending() == [b])
        #expect(gate.requests.count == 1)
    }

    @Test func overlappingDrainReturnsAtOnce() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        let gate = GatedTransport()
        let client = EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate)
        try await s.queue.add([a])
        let queue = s.queue
        let first = Task { await queue.drain(using: client) }
        await gate.waitForRequest()
        let second = await s.queue.drain(using: client)
        #expect(second == DeletionDrainReport())
        gate.release(with: JobScript.deleted(a))
        _ = await first.value
        #expect(gate.requests.count == 1)
    }

    @Test func cancelledDrainKeepsEverything() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        let gate = GatedTransport()
        let client = EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate)
        try await s.queue.add([a, b])
        let queue = s.queue
        let draining = Task { await queue.drain(using: client) }
        await gate.waitForRequest()
        draining.cancel()
        let report = await draining.value
        #expect(report == DeletionDrainReport(deleted: 0, kept: 2, dropped: 0, stopped: false))
        #expect(gate.requests.count == 1)
    }

    @Test func unreadableFileIsEmpty() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try Data("not json".utf8).write(to: s.file)
        #expect(await s.queue.pending().isEmpty)
        let valid = #"{"job_id":"\#(a.rawValue)","queued_at":"2026-11-01T00:00:00Z"}"#
        let text = #"{"jobs":[{"job_id":"bad id!"},{"job_id":7},"junk",\#(valid)]}"#
        try Data(text.utf8).write(to: s.file)
        #expect(await s.queue.pending() == [a])
    }

    @Test func missingQueuedAtGetsTheTimeItWasRead() async throws {
        let s = try Setup()
        defer { s.cleanup() }
        try Data(#"{"jobs":[{"job_id":"\#(a.rawValue)"}]}"#.utf8).write(to: s.file)
        s.transport.enqueue(JobScript.error(409, "job is running"))
        var report = await s.queue.drain(using: s.client)
        #expect(report.kept == 1 && report.dropped == 0)
        // Read again a month later, the entry is stamped with that time, not an old one.
        s.clock.advance(by: 40 * 86_400)
        s.transport.enqueue(JobScript.error(409, "job is running"))
        report = await s.queue.drain(using: s.client)
        #expect(report.kept == 1 && report.dropped == 0)
    }
}
