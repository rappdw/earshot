import Foundation
import Testing
import EarshotCore

/// A warmer wired to a fake earmark. whoami and the warm route answer from
/// `whoami` and `warm`, which a test can change; every request is recorded by the transport.
private final class WarmRig: @unchecked Sendable {
    enum Answer: Sendable {
        case response(Int, String)
        case failure
    }

    let transport = FakeTransport()
    let clock = FakeClock()
    let sink = MemoryLogSink()
    let dir: URL
    let stampURL: URL
    private let lock = NSLock()
    private var whoamiAnswer: Answer = .response(200, #"{"label":"operator","api_version":"1.4"}"#)
    private var warmAnswer: Answer = .response(202, #"{"state":"loading"}"#)

    init() throws {
        dir = try RepoFiles.temporaryDirectory()
        stampURL = dir.appendingPathComponent("warm.json")
        transport.setHandler { [self] request in
            let answer = lock.withLock { request.url.path.hasSuffix("/whoami") ? whoamiAnswer : warmAnswer }
            switch answer {
            case .response(let status, let body): return .json(status, body)
            case .failure: throw URLError(.timedOut)
            }
        }
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    func setWhoami(_ answer: Answer) { lock.withLock { whoamiAnswer = answer } }
    func setWarm(_ answer: Answer) { lock.withLock { warmAnswer = answer } }
    func setVersion(_ version: String) { setWhoami(.response(200, #"{"label":"operator","api_version":"\#(version)"}"#)) }

    func warmer(transport override: (any HTTPTransport)? = nil, stamp: Bool = true,
                endpoint: EarmarkEndpoint = TestEnv.endpoint, configured: Bool = true,
                clock override2: (any Clock)? = nil) -> SummaryWarmer {
        let transport: any HTTPTransport = override ?? self.transport
        return SummaryWarmer(environment: SummaryWarmerEnvironment(
            clock: override2 ?? clock, logger: AppLogger(category: "summary-warm", sink: sink),
            stampFile: stamp ? stampURL : nil,
            makeClient: { configured ? EarmarkClient(endpoint: endpoint, token: TestEnv.token, transport: transport) : nil }))
    }

    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }
    var lines: [String] { sink.entries.map(\.message) }

    /// A meeting folder with transcript.json, and notes.md when given.
    func meeting(title: String = "Weekly sync", notes: Bool = false) throws -> MeetingFolder {
        let folder = try MeetingFolder.create(in: dir, startedAt: FakeClock.defaultStart, title: title,
                                              timeZone: TimeZone(identifier: "UTC")!)
        try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.fileURL("transcript.json"))
        try Data("# Transcript\n\nthe budget".utf8).write(to: folder.fileURL("transcript.md"))
        if notes { try Data("notes".utf8).write(to: folder.fileURL("notes.md")) }
        return folder
    }
}

private final class EndpointBox: @unchecked Sendable {
    private let lock = NSLock()
    private var endpoint: EarmarkEndpoint
    init(_ endpoint: EarmarkEndpoint) { self.endpoint = endpoint }
    var value: EarmarkEndpoint {
        get { lock.withLock { endpoint } }
        set { lock.withLock { endpoint = newValue } }
    }
}

struct SummaryWarmerTests {
    // MARK: Outcomes

    struct OutcomeCase: Sendable, CustomTestStringConvertible {
        let name: String
        let answer: WarmRigAnswer
        let expected: SummaryWarmResult
        var testDescription: String { name }
    }

    typealias WarmRigAnswer = SummaryWarmerTests.Answer
    enum Answer: Sendable {
        case response(Int, String)
        case failure
    }

    static let outcomeCases: [OutcomeCase] = [
        OutcomeCase(name: "loading", answer: .response(202, #"{"state":"loading"}"#), expected: .accepted),
        OutcomeCase(name: "always_loaded", answer: .response(202, #"{"state":"always_loaded"}"#), expected: .accepted),
        OutcomeCase(name: "new state", answer: .response(202, #"{"state":"warming-v2"}"#), expected: .accepted),
        OutcomeCase(name: "empty object", answer: .response(202, "{}"), expected: .accepted),
        OutcomeCase(name: "array", answer: .response(202, "[]"), expected: .accepted),
        OutcomeCase(name: "not json", answer: .response(202, "nope"), expected: .accepted),
        OutcomeCase(name: "empty body", answer: .response(202, ""), expected: .accepted),
        OutcomeCase(name: "401", answer: .response(401, #"{"detail":"bad token"}"#), expected: .tokenRejected),
        OutcomeCase(name: "503", answer: .response(503, #"{"detail":"off"}"#), expected: .unavailable),
        OutcomeCase(name: "404", answer: .response(404, ""), expected: .otherStatus),
        OutcomeCase(name: "500", answer: .response(500, "boom"), expected: .otherStatus),
        OutcomeCase(name: "429", answer: .response(429, ""), expected: .otherStatus),
        OutcomeCase(name: "200", answer: .response(200, #"{"state":"loading"}"#), expected: .otherStatus),
        OutcomeCase(name: "timed out", answer: .failure, expected: .noResponse),
    ]

    @Test(arguments: outcomeCases)
    func outcomes(_ c: OutcomeCase) async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        switch c.answer {
        case .response(let status, let body): rig.setWarm(.response(status, body))
        case .failure: rig.setWarm(.failure)
        }
        let outcome = await rig.warmer().warm(.submit)
        #expect(outcome == .done(c.expected))
        #expect(rig.lines == ["summary warm submit: \(c.expected.rawValue)"])
        #expect(rig.sink.entries.allSatisfy { $0.level == .info && $0.category == "summary-warm" })
    }

    // MARK: The version

    struct VersionCase: Sendable, CustomTestStringConvertible {
        let name: String
        let answer: WarmRigAnswer
        let refusal: SummaryWarmResult?
        var testDescription: String { name }
    }

    static let versionCases: [VersionCase] = [
        VersionCase(name: "1.3", answer: .response(200, #"{"api_version":"1.3"}"#), refusal: .serverTooOld),
        VersionCase(name: "1.2.9", answer: .response(200, #"{"api_version":"1.2.9"}"#), refusal: .serverTooOld),
        VersionCase(name: "missing key", answer: .response(200, #"{"label":"a"}"#), refusal: .versionUnknown),
        VersionCase(name: "number", answer: .response(200, #"{"api_version":1.4}"#), refusal: .versionUnknown),
        VersionCase(name: "v1.4", answer: .response(200, #"{"api_version":"v1.4"}"#), refusal: .versionUnknown),
        VersionCase(name: "1.4-beta", answer: .response(200, #"{"api_version":"1.4-beta"}"#), refusal: .versionUnknown),
        VersionCase(name: "404", answer: .response(404, ""), refusal: .versionUnknown),
        VersionCase(name: "401", answer: .response(401, ""), refusal: .versionUnknown),
        VersionCase(name: "503", answer: .response(503, ""), refusal: .versionUnknown),
        VersionCase(name: "no response", answer: .failure, refusal: .versionUnknown),
        VersionCase(name: "array", answer: .response(200, "[]"), refusal: .versionUnknown),
        VersionCase(name: "1.4", answer: .response(200, #"{"api_version":"1.4"}"#), refusal: nil),
        VersionCase(name: "1.4.0", answer: .response(200, #"{"api_version":"1.4.0"}"#), refusal: nil),
        VersionCase(name: "1.10", answer: .response(200, #"{"api_version":"1.10"}"#), refusal: nil),
        VersionCase(name: "2.0", answer: .response(200, #"{"api_version":"2.0"}"#), refusal: nil),
    ]

    @Test(arguments: versionCases)
    func versionGate(_ c: VersionCase) async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        switch c.answer {
        case .response(let status, let body): rig.setWhoami(.response(status, body))
        case .failure: rig.setWhoami(.failure)
        }
        let outcome = await rig.warmer().warm(.opened)
        if let refusal = c.refusal {
            #expect(outcome == .done(refusal))
            #expect(rig.calls == ["GET /v1/whoami"])
            #expect(rig.lines == ["summary warm opened: \(refusal.rawValue)"])
        } else {
            #expect(outcome == .done(.accepted))
            #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        }
    }

    @Test func secondAttemptSkipsWhoami() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer()
        _ = await warmer.warm(.submit)
        rig.clock.advance(by: 120)
        _ = await warmer.warm(.transcript)
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm", "POST /v1/summaries/warm"])
    }

    @Test func oldServerAskedEachAttempt() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        rig.setVersion("1.3")
        let warmer = rig.warmer()
        _ = await warmer.warm(.submit)
        rig.clock.advance(by: 120)
        _ = await warmer.warm(.submit)
        #expect(rig.calls == ["GET /v1/whoami", "GET /v1/whoami"])
    }

    @Test func upgradeIsPickedUpWithoutRelaunch() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        rig.setVersion("1.3")
        let warmer = rig.warmer()
        #expect(await warmer.warm(.submit) == .done(.serverTooOld))
        rig.setVersion("1.4")
        rig.clock.advance(by: 120)
        #expect(await warmer.warm(.submit) == .done(.accepted))
        #expect(rig.calls == ["GET /v1/whoami", "GET /v1/whoami", "POST /v1/summaries/warm"])
    }

    @Test func warm404ForgetsVersion() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer()
        _ = await warmer.warm(.submit)
        rig.setWarm(.response(404, ""))
        rig.clock.advance(by: 120)
        #expect(await warmer.warm(.submit) == .done(.otherStatus))
        rig.setWarm(.response(202, "{}"))
        rig.clock.advance(by: 120)
        #expect(await warmer.warm(.submit) == .done(.accepted))
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm", "POST /v1/summaries/warm",
                              "GET /v1/whoami", "POST /v1/summaries/warm"])
    }

    @Test func versionIsPerServer() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let other = try #require(EarmarkEndpoint(string: "https://other.example.invalid"))
        let current = EndpointBox(TestEnv.endpoint)
        let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
            clock: rig.clock, logger: AppLogger(category: "summary-warm", sink: rig.sink), stampFile: nil,
            makeClient: { [transport = rig.transport] in
                EarmarkClient(endpoint: current.value, token: TestEnv.token, transport: transport)
            }))
        _ = await warmer.warm(.submit)
        rig.clock.advance(by: 120)
        _ = await warmer.warm(.submit)
        current.value = other
        rig.clock.advance(by: 120)
        _ = await warmer.warm(.submit)
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm", "POST /v1/summaries/warm",
                              "GET /v1/whoami", "POST /v1/summaries/warm"])
        #expect(rig.transport.requests[3].url.host == "other.example.invalid")
    }

    // MARK: The limit

    @Test func limitAcrossTriggers() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer()
        #expect(await warmer.warm(.submit) == .done(.accepted))
        rig.clock.advance(by: 60)
        #expect(await warmer.warm(.opened) == .tooSoon)
        rig.clock.advance(by: 59)
        #expect(await warmer.warm(.transcript) == .tooSoon)
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        rig.clock.advance(by: 1)
        #expect(await warmer.warm(.transcript) == .done(.accepted))
        #expect(rig.calls.count == 3)
        #expect(rig.lines == ["summary warm submit: accepted", "summary warm transcript: accepted"])
    }

    @Test func concurrentAttemptsSendOnce() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let gate = GatedTransport()
        let warmer = rig.warmer(transport: gate)
        let tasks = (0..<10).map { _ in warmer.fire(.submit) }
        await gate.waitForRequest()
        gate.release(with: .json(200, #"{"api_version":"1.4"}"#))
        // The warm POST follows the whoami; wait until it is held, then answer it.
        while gate.requests.count < 2 { await Task.yield() }
        gate.release(with: .json(202, #"{"state":"loading"}"#))
        var outcomes: [SummaryWarmOutcome] = []
        for task in tasks { outcomes.append(await task.value) }
        await warmer.waitForIdle()
        #expect(outcomes.filter { $0 == .done(.accepted) }.count == 1)
        #expect(outcomes.filter { $0 == .tooSoon }.count == 9)
        #expect(gate.requests.map(\.url.path) == ["/v1/whoami", "/v1/summaries/warm"])
    }

    @Test func skippedAttemptSpendsSlot() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        rig.setVersion("1.3")
        let warmer = rig.warmer()
        #expect(await warmer.warm(.submit) == .done(.serverTooOld))
        rig.clock.advance(by: 60)
        #expect(await warmer.warm(.submit) == .tooSoon)
        #expect(rig.calls == ["GET /v1/whoami"])
    }

    @Test func notSetUpDoesNotSpendSlot() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let off = rig.warmer(configured: false)
        #expect(await off.warm(.submit) == .notSetUp)
        #expect(rig.calls.isEmpty)
        #expect(rig.lines.isEmpty)
        #expect(rig.sink.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rig.stampURL.path))
        // A set-up warmer on the same stamp is not held back.
        #expect(await rig.warmer().warm(.submit) == .done(.accepted))
    }

    // MARK: A relaunch

    @Test func relaunchInsideWindowIsTooSoon() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        _ = await rig.warmer().warm(.submit)
        let before = rig.calls.count
        rig.clock.advance(by: 119)
        let relaunched = rig.warmer()
        #expect(await relaunched.warm(.opened) == .tooSoon)
        #expect(rig.calls.count == before)
        rig.clock.advance(by: 1)
        #expect(await relaunched.warm(.opened) == .done(.accepted))
        // A fresh process asks whoami again.
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm",
                              "GET /v1/whoami", "POST /v1/summaries/warm"])
    }

    @Test func clockMovedBackIsDue() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        try SummaryWarmStamp(fileURL: rig.stampURL).save(FakeClock.defaultStart.addingTimeInterval(600))
        #expect(await rig.warmer().warm(.submit) == .done(.accepted))
        #expect(SummaryWarmStamp(fileURL: rig.stampURL).load() == FakeClock.defaultStart)
    }

    @Test func unreadableStampIsDue() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        try Data("garbage".utf8).write(to: rig.stampURL)
        #expect(await rig.warmer().warm(.submit) == .done(.accepted))
        #expect(SummaryWarmStamp(fileURL: rig.stampURL).load() == FakeClock.defaultStart)
    }

    @Test func stampWriteFailureStillSends() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let missing = rig.dir.appendingPathComponent("missing/warm.json")
        let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
            clock: rig.clock, logger: AppLogger(category: "summary-warm", sink: rig.sink), stampFile: missing,
            makeClient: { [transport = rig.transport] in
                EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport)
            }))
        #expect(await warmer.warm(.submit) == .done(.accepted))
        #expect(rig.lines == ["summary warm submit: accepted"])
    }

    @Test func stampIsSavedBeforeAnyRequest() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let gate = GatedTransport()
        let warmer = rig.warmer(transport: gate)
        let task = warmer.fire(.submit)
        await gate.waitForRequest()
        #expect(SummaryWarmStamp(fileURL: rig.stampURL).load() == FakeClock.defaultStart)
        task.cancel()
        _ = await task.value
    }

    // MARK: Fire and forget

    @Test func fireReturnsBeforeAnswer() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let gate = GatedTransport()
        let warmer = rig.warmer(transport: gate)
        let task = warmer.fire(.submit)
        await gate.waitForRequest()
        #expect(gate.requests.map(\.url.path) == ["/v1/whoami"])
        gate.release(with: .json(200, #"{"api_version":"1.4"}"#))
        while gate.requests.count < 2 { await Task.yield() }
        gate.release(with: .json(202, #"{"state":"loading"}"#))
        await warmer.waitForIdle()
        #expect(await task.value == .done(.accepted))
        #expect(gate.requests.map(\.url.path) == ["/v1/whoami", "/v1/summaries/warm"])
    }

    @Test func waitForIdleCoversManyFiresAndMeetingOpened() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer()
        for _ in 0..<50 { warmer.fire(.submit) }
        warmer.meetingOpened { nil }
        await warmer.waitForIdle()
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm"])
    }

    @Test func noRetryAfterFailure() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        rig.setWarm(.response(503, #"{"detail":"off"}"#))
        let warmer = rig.warmer()
        #expect(await warmer.fire(.submit).value == .done(.unavailable))
        await warmer.waitForIdle()
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        #expect(rig.clock.sleeps.isEmpty)
    }

    @Test func noRetryAfterNoResponse() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        rig.setWarm(.failure)
        let warmer = rig.warmer()
        #expect(await warmer.fire(.transcript).value == .done(.noResponse))
        #expect(rig.calls == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        #expect(rig.clock.sleeps.isEmpty)
    }

    // MARK: Opened

    @Test func meetingOpenedWarmsUnsummarized() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let folder = try rig.meeting()
        let warmer = rig.warmer()
        let outcome = await warmer.meetingOpened { folder }.value
        #expect(outcome == .done(.accepted))
        #expect(rig.lines == ["summary warm opened: accepted"])
    }

    @Test func meetingOpenedSkipsSummarizedWithoutClaiming() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let folder = try rig.meeting(notes: true)
        let warmer = rig.warmer()
        #expect(await warmer.meetingOpened { folder }.value == nil)
        #expect(rig.calls.isEmpty)
        #expect(rig.lines.isEmpty)
        #expect(await warmer.warm(.submit) == .done(.accepted))
    }

    @Test func meetingOpenedNilFolderDoesNothing() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer()
        #expect(await warmer.meetingOpened { nil }.value == nil)
        #expect(await warmer.warmIfUnsummarized(nil) == nil)
        #expect(rig.calls.isEmpty)
        #expect(rig.lines.isEmpty)
    }

    // MARK: Privacy and scope

    @Test func logAndRequestsCarryNoMeetingData() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let folder = try rig.meeting(title: "Secret plan")
        let warmer = rig.warmer()
        _ = await warmer.meetingOpened { folder }.value
        let stamp = try String(contentsOf: rig.stampURL, encoding: .utf8)
        var text = rig.lines.joined(separator: "\n") + stamp
        for sent in rig.transport.sent {
            text += sent.request.url.absoluteString
            text += sent.request.headers.fields.filter { $0.name != "Authorization" }
                .map { $0.name + $0.value }.joined()
            text += String(decoding: sent.body ?? Data(), as: UTF8.self)
        }
        #expect(!rig.lines.isEmpty)
        for secret in ["Secret plan", "secret-plan", folder.name, TestEnv.tokenText, "budget"] {
            #expect(!text.contains(secret))
        }
        #expect(rig.transport.sent.allSatisfy { $0.body == nil })
        #expect(!rig.lines.joined().contains(TestEnv.tokenText))
    }

    @Test func neverStartsSummary() async throws {
        let rig = try WarmRig(); defer { rig.cleanup() }
        let folder = try rig.meeting()
        let warmer = rig.warmer()
        _ = await warmer.meetingOpened { folder }.value
        #expect(!rig.calls.contains { $0.contains("/v1/summaries") && !$0.hasSuffix("/warm") })
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL(".earmark-summary.json").path))
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
        #expect(Set(TestEnv.contents(folder.url)) == ["transcript.json", "transcript.md"])
    }

    @Test func summarizeDoesNotWaitForWarm() async throws {
        let h = try SummaryHarness(); defer { h.cleanup() }
        let folder = try h.meeting()
        let gate = GatedTransport()
        let rig = try WarmRig(); defer { rig.cleanup() }
        let warmer = rig.warmer(transport: gate)
        let held = warmer.fire(.submit)
        await gate.waitForRequest()

        let id = TestEnv.jobID
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
        #expect(gate.requests.count == 1)

        held.cancel()
        _ = await held.value
    }
}
