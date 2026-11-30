import Foundation
import Testing
import EarshotCore

struct JobRunnerRetryTests {
    private let id = TestEnv.jobID

    private func pollURL(_ id: JobID) -> String { "/v1/jobs/\(id)" }

    private func waitingHarness() throws -> RunnerHarness {
        let h = try RunnerHarness()
        try h.store.save(h.state(.waiting))
        return h
    }

    private func finishes(_ outcome: JobOutcome<EarmarkTranscript>) -> Bool {
        if case .finished = outcome { return true }
        return false
    }

    @Test func pollsOnTheClock() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let sleepsAtPoll = Counts()
        let polls = Counts()
        h.transport.setHandler { request in
            let path = request.url.path
            switch request.method {
            case .post: return JobScript.accepted()
            default:
                if path.hasSuffix("/transcript") { return JobScript.transcript() }
                sleepsAtPoll.add(h.clock.sleeps.count)
                let n = polls.add(1)
                return JobScript.job(n == 1 ? "queued" : n == 2 ? "running" : "done")
            }
        }
        _ = try await h.transcriptionRunner().run()
        #expect(h.clock.sleeps == [10, 10])
        #expect(sleepsAtPoll.values == [0, 1, 2])
        #expect(h.clock.now() == FakeClock.defaultStart.addingTimeInterval(20))
    }

    @Test func customPollInterval() async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner(policy: JobRunnerPolicy(pollInterval: 2.5)).run()
        #expect(h.clock.sleeps == [2.5])
    }

    @Test func unknownStatusKeepsPolling() async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job("paused"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
        #expect(h.clock.sleeps == [10])
    }

    @Test func acceptedDoneStillPolls() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted(status: "done"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run()
        #expect(h.calls.filter { $0 == "GET /v1/jobs/\(id)" }.count == 1)
        #expect(h.clock.sleeps.isEmpty)
    }

    enum Transient: CaseIterable, CustomTestStringConvertible {
        case noResponse, bad502, store503, html504, retryAfter503
        var testDescription: String { "\(self)" }
        func enqueue(_ t: FakeTransport) {
            switch self {
            case .noResponse: t.enqueue(failure: URLError(.timedOut))
            case .bad502: t.enqueue(JobScript.error(502, "bad gateway"))
            case .store503: t.enqueue(JobScript.error(503, "the job store is unavailable; try again shortly"))
            case .html504: t.enqueue(JobScript.html(504))
            case .retryAfter503: t.enqueue(JobScript.error(503, "the job store is unavailable", retryAfter: "5"))
            }
        }
    }

    @Test(arguments: Transient.allCases)
    func transientPollErrorsRetried(kind: Transient) async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        kind.enqueue(h.transport)
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
        #expect(h.clock.sleeps == [10])
        #expect(h.uploads == 0)
    }

    @Test func thirtyRetriesThenSuccess() async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        h.enqueueNoResponse(30)
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
        #expect(h.clock.sleeps == Array(repeating: 10, count: 30))
    }

    @Test func thirtyFirstFailureStops() async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        h.enqueueNoResponse(31)
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect((error as? EarmarkError)?.reason == .noResponse)
        #expect(h.calls.filter { $0 == "GET /v1/jobs/\(id)" }.count == 31)
        #expect(h.clock.sleeps.count == 30)
        #expect(h.store.current?.phase == .waiting)
        #expect(h.store.current?.jobID == id)
    }

    @Test func counterResetsOnSuccess() async throws {
        let h = try waitingHarness()
        defer { h.cleanup() }
        h.enqueueNoResponse(20)
        h.transport.enqueue(JobScript.job("running"))
        h.enqueueNoResponse(20)
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
    }

    @Test func transientFetchRetried() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        try h.store.save(h.state(.done))
        h.transport.enqueue(JobScript.error(502, "bad gateway"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
        #expect(h.clock.sleeps == [10])
    }

    @Test func submitTransientRetried() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.enqueueNoResponse()
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(finishes(outcome))
        #expect(h.uploads == 3)
        #expect(h.clock.sleeps == [10, 10])
    }

    @Test func submitStopsAfterRequestLimit() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.enqueueNoResponse(3)
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect((error as? EarmarkError)?.reason == .noResponse)
        #expect(h.uploads == 3)
        #expect(h.store.current?.phase == .submitting)
    }

    @Test func retryAfterStretchesTheWait() async throws {
        let runner = try RunnerHarness().transcriptionRunner()
        func delay(_ retryAfter: TimeInterval?) -> TimeInterval {
            runner.retryDelay(after: EarmarkError(status: 503, detail: "", reason: .unavailable(retryAfter: retryAfter)))
        }
        #expect(delay(nil) == 10)
        #expect(delay(5) == 10)
        #expect(delay(30) == 30)
        #expect(delay(500) == 60)
        for (header, expected) in [(nil, 10.0), ("5", 10), ("30", 30), ("500", 60)] as [(String?, Double)] {
            let h = try waitingHarness()
            defer { h.cleanup() }
            h.transport.enqueue(JobScript.error(503, "busy", retryAfter: header))
            h.transport.enqueue(JobScript.job("done"))
            h.transport.enqueue(JobScript.transcript())
            _ = try await h.transcriptionRunner().run()
            #expect(h.clock.sleeps == [expected], "\(String(describing: header))")
        }
    }

    @Test func nonTransientErrorsStop() async throws {
        let cases: [(HTTPResponse, (EarmarkError) -> Bool)] = [
            (JobScript.error(401, "bad token"), { $0.reason == .unauthorized }),
            (JobScript.error(500, "boom"), { $0.status == 500 }),
            (.json(200, "{}"), { $0.reason == .unexpectedResponse }),
        ]
        for (response, check) in cases {
            let h = try waitingHarness()
            defer { h.cleanup() }
            h.transport.enqueue(response)
            let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
            #expect((error as? EarmarkError).map(check) == true)
            #expect(h.transport.requests.count == 1)
            #expect(h.store.current?.phase == .waiting)
            #expect(h.store.current?.jobID == id)
        }
        let h = try RunnerHarness()
        defer { h.cleanup() }
        try h.store.save(h.state(.done))
        h.transport.enqueue(JobScript.error(409, "not done"))
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect((error as? EarmarkError)?.reason == .conflict)
        #expect(h.store.current?.phase == .done)
    }

    @Test func isTransientTable() {
        func t(_ e: EarmarkError) -> Bool { JobRunner<TranscriptionJob>.isTransient(e) }
        #expect(t(EarmarkError(status: nil, detail: "x")))
        for status in [502, 503, 504] { #expect(t(EarmarkError(status: status, detail: "x")), "\(status)") }
        for status in [401, 404, 409, 410, 413, 415, 422, 500, 501, 200] {
            #expect(!t(EarmarkError(status: status, detail: "x")), "\(status)")
        }
        #expect(!t(EarmarkError(status: 503, detail: "x", reason: .summariesNotConfigured)))
        #expect(!t(EarmarkError(status: 200, detail: "x", reason: .unexpectedResponse)))
    }
}

final class Counts: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int] = []
    @discardableResult
    func add(_ n: Int) -> Int { lock.withLock { items.append(n); return items.count } }
    var values: [Int] { lock.withLock { items } }
}
