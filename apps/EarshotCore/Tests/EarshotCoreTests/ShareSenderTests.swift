import Foundation
import Testing
import EarshotCore

struct ShareSenderTests {
    private static let link = "https://youtu.be/k3Jx9Qp2LmA"

    struct Offline: Error {}

    /// A temp group container, a fake earmark transport, and a sender over them.
    private final class Rig: @unchecked Sendable {
        let files: ShareFiles
        let transport = FakeTransport()
        let clock = FakeClock()
        let sink = MemoryLogSink()
        let protect = ShareProtectLog()

        init(folder: Bool = true) throws { files = try ShareFiles(createFolder: folder) }
        func cleanup() { files.cleanup() }

        var setup: Data {
            ShareSetup(endpoint: TestEnv.endpoint,
                       settings: EarshotSettings(glossary: "Alex, earmark", language: "en"))!.encoded()
        }

        func sender(inbox: ShareInbox?? = nil) -> ShareSender {
            ShareSender(inbox: inbox ?? files.inbox, clock: clock, logger: AppLogger(category: "share", sink: sink),
                        protect: protect.closure)
        }

        func share(_ text: String? = ShareSenderTests.link, setup: Data?? = nil, token: EarmarkToken? = TestEnv.token,
                   inbox: ShareInbox?? = nil) async -> ShareOutcome {
            await sender(inbox: inbox).share(text, setupData: setup ?? self.setup, token: token, transport: transport)
        }

        /// The one handoff file's JSON.
        func handoff() -> [String: Any]? { files.onlyHandoff() }
    }

    private func body(_ request: HTTPRequest) throws -> [String: Any] {
        guard case .bytes(let data) = request.body,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        return object
    }

    // MARK: Sent

    @Test func sentRecordsTheJob() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.transport.enqueue(JobScript.accepted(TestEnv.jobID))
        let outcome = await rig.share()
        #expect(outcome == .sent)
        #expect(outcome.message == ShareText.sent)
        #expect(!outcome.isProblem)
        let request = try #require(rig.transport.requests.first)
        #expect(rig.transport.requests.count == 1)
        #expect(request.method == .post)
        #expect(request.url.path == "/v1/links")
        #expect(request.headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
        let sent = try body(request)
        #expect(sent["url"] as? String == Self.link)
        #expect(sent["initial_prompt"] as? String == "Alex, earmark")
        #expect(sent["language"] as? String == "en")
        let file = try #require(rig.handoff())
        #expect(file["job_id"] as? String == TestEnv.jobID.rawValue)
        #expect(file["url"] as? String == Self.link)
        #expect(file["initial_prompt"] as? String == "Alex, earmark")
        #expect(file["language"] as? String == "en")
        let name = try #require(rig.files.onlyHandoffName())
        #expect(name == (file["id"] as? String ?? "") + ".json")
        #expect(rig.sink.entries.map(\.message) == ["shared link sent"])
    }

    @Test func paddedLinkIsSentTrimmed() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.transport.enqueue(JobScript.accepted(TestEnv.jobID))
        let outcome = await rig.share(" \(Self.link)\n")
        #expect(outcome == .sent)
        let request = try #require(rig.transport.requests.first)
        #expect(try body(request)["url"] as? String == Self.link)
    }

    @Test func sharedAtIsTheClockInWholeSeconds() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.clock.advance(by: 0.75)
        rig.transport.enqueue(JobScript.accepted())
        _ = await rig.share()
        #expect(try #require(rig.handoff())["shared_at"] as? String == ShareFiles.shareTime)
    }

    @Test func theLinkIsSentAsTypedAfterTrimming() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.transport.enqueue(JobScript.accepted())
        _ = await rig.share("  \(Self.link)?si=a%2Fb\n")
        #expect(try body(try #require(rig.transport.requests.first))["url"] as? String == Self.link + "?si=a%2Fb")
    }

    @Test func fileIsWrittenBeforeTheRequest() async throws {
        final class Seen: @unchecked Sendable {
            private let lock = NSLock()
            private var found: [String: Any]?
            func set(_ value: [String: Any]?) { lock.withLock { found = value } }
            var value: [String: Any]? { lock.withLock { found } }
        }
        let rig = try Rig(); defer { rig.cleanup() }
        let seen = Seen()
        let files = rig.files
        rig.transport.setHandler { _ in
            seen.set(files.onlyHandoff())
            return JobScript.accepted(TestEnv.jobID)
        }
        _ = await rig.share()
        let before = try #require(seen.value, "the file existed when the request was sent")
        #expect(before["job_id"] is NSNull)
        #expect(before["url"] as? String == Self.link)
        #expect(try #require(rig.handoff())["job_id"] as? String == TestEnv.jobID.rawValue)
    }

    @Test func timeoutIsTenSeconds() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.transport.enqueue(JobScript.accepted())
        _ = await rig.share()
        #expect(ShareSender.timeout == 10)
        #expect(rig.transport.requests.first?.timeout == ShareSender.timeout)
    }

    @Test func theFolderIsProtectedBeforeEverySave() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.transport.enqueue(JobScript.accepted())
        _ = await rig.share()
        #expect(rig.protect.calls == [rig.files.folder, rig.files.folder])   // the link, then the job id
    }

    // MARK: Refused

    @Test func everyRefusalTextIsShownVerbatim() async throws {
        let rows = try ContractRefusals.rows()
        #expect(rows.count == 20)
        for row in rows {
            let rig = try Rig(); defer { rig.cleanup() }
            rig.transport.enqueue(JobScript.error(row.status, row.text))
            let outcome = await rig.share()
            #expect(outcome == .refused(detail: row.text), Comment(rawValue: row.text))
            #expect(outcome.message == row.text)
            #expect(outcome.isProblem)
            #expect(rig.files.inboxNames().isEmpty, "a refused link is not kept")
            #expect(rig.transport.requests.count == 1)
        }
    }

    @Test func emptyDetailUsesTheFallback() async throws {
        for answer in [HTTPResponse(status: 422, headers: HTTPHeaders(), body: Data()),
                       JobScript.error(422, ""), JobScript.error(415, " \n\t ")] {
            let rig = try Rig(); defer { rig.cleanup() }
            rig.transport.enqueue(answer)
            let outcome = await rig.share()
            #expect(outcome.message == ShareText.refusedWithoutText)
            #expect(outcome.isProblem)
            #expect(rig.files.inboxNames().isEmpty)
        }
    }

    // MARK: Saved for later

    private func saved(_ answer: HTTPResponse? = nil, failure: (any Error)? = nil) async throws -> (ShareOutcome, Rig) {
        let rig = try Rig()
        if let answer { rig.transport.enqueue(answer) }
        if let failure { rig.transport.enqueue(failure: failure) }
        return (await rig.share(), rig)
    }

    private func expectKept(_ rig: Rig, line: String) throws {
        let file = try #require(rig.handoff(), "the link is kept")
        #expect(file["job_id"] is NSNull)
        #expect(file["url"] as? String == Self.link)
        #expect(rig.sink.entries.map(\.message) == [line])
        #expect(rig.transport.requests.count == 1)
    }

    @Test func noAnswerSavesTheLink() async throws {
        let (outcome, rig) = try await saved(failure: Offline()); defer { rig.cleanup() }
        #expect(outcome == .saved(.unreachable))
        #expect(outcome.message == ShareText.savedUnreachable)
        #expect(!outcome.isProblem)
        try expectKept(rig, line: "shared link saved for later unreachable")
    }

    @Test func serverBusySavesTheLink() async throws {
        for status in [502, 503, 504] {
            let (outcome, rig) = try await saved(JobScript.error(status, "busy")); defer { rig.cleanup() }
            #expect(outcome == .saved(.unreachable), Comment(rawValue: "\(status)"))
            try expectKept(rig, line: "shared link saved for later unreachable")
        }
    }

    @Test func tokenRejectedSavesTheLink() async throws {
        let (outcome, rig) = try await saved(JobScript.error(401, "bad token")); defer { rig.cleanup() }
        #expect(outcome == .saved(.tokenRejected))
        #expect(outcome.message == ShareText.savedTokenRejected)
        try expectKept(rig, line: "shared link saved for later tokenRejected")
    }

    @Test func oldEarmarkSavesTheLink() async throws {
        let (outcome, rig) = try await saved(JobScript.error(404, "Not Found")); defer { rig.cleanup() }
        #expect(outcome == .saved(.earmarkTooOld))
        #expect(outcome.message == ShareText.savedEarmarkTooOld)
        try expectKept(rig, line: "shared link saved for later earmarkTooOld")
    }

    @Test func otherErrorSavesTheLink() async throws {
        for answer in [JobScript.error(500, "boom"), HTTPResponse.json(202, "not a job")] {
            let (outcome, rig) = try await saved(answer); defer { rig.cleanup() }
            #expect(outcome == .saved(.other))
            #expect(outcome.message == ShareText.savedOther)
            try expectKept(rig, line: "shared link saved for later other")
        }
    }

    @Test func cancelledSavesTheLink() async throws {
        let (outcome, rig) = try await saved(failure: CancellationError()); defer { rig.cleanup() }
        #expect(outcome == .saved(.unreachable))
        try expectKept(rig, line: "shared link saved for later unreachable")
    }

    // MARK: Not sent at all

    @Test func notSetUpWithoutSetupTokenOrFolder() async throws {
        let cases: [(String, (Rig) async -> ShareOutcome)] = [
            ("no setup", { await $0.share(setup: .some(nil)) }),
            ("unreadable setup", { await $0.share(setup: Data("{}".utf8)) }),
            ("no token", { await $0.share(token: nil) }),
            ("no inbox", { await $0.share(inbox: .some(nil)) }),
        ]
        for (name, run) in cases {
            let rig = try Rig(); defer { rig.cleanup() }
            let outcome = await run(rig)
            #expect(outcome == .notSetUp, Comment(rawValue: name))
            #expect(outcome.message == ShareText.notSetUp)
            #expect(outcome.isProblem)
            #expect(rig.transport.requests.isEmpty, Comment(rawValue: name))
            #expect(rig.files.inboxNames().isEmpty, Comment(rawValue: name))
            #expect(rig.sink.entries.map(\.message) == ["share without setup"])
        }
        let missing = try Rig(folder: false); defer { missing.cleanup() }
        let outcome = await missing.share()
        #expect(outcome == .notSetUp)
        #expect(missing.transport.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: missing.files.folder.path), "the extension never makes the folder")
    }

    @Test func notALinkOrNoLink() async throws {
        let cases: [(String?, ShareOutcome)] = [
            (nil, .noLink), ("", .notALink(.empty)), ("ftp://example.invalid/x", .notALink(.notHTTP)),
            ("just words", .notALink(.notHTTP)), ("https://example.invalid/a b", .notALink(.notALink)),
            ("https://example.invalid/" + String(repeating: "a", count: 2100), .notALink(.tooLong)),
        ]
        for (text, expected) in cases {
            let rig = try Rig(); defer { rig.cleanup() }
            let outcome = await rig.share(text)
            #expect(outcome == expected)
            #expect(outcome.isProblem)
            #expect(rig.transport.requests.isEmpty)
            #expect(rig.files.inboxNames().isEmpty)
        }
        #expect(ShareOutcome.notALink(.tooLong).message == ShareText.tooLong)
        #expect(ShareOutcome.notALink(.notHTTP).message == ShareText.notALink)
        #expect(ShareOutcome.notALink(.notALink).message == ShareText.notALink)
        #expect(ShareOutcome.notALink(.empty).message == ShareText.notALink)
        #expect(ShareOutcome.noLink.message == ShareText.noLink)
    }

    @Test func couldNotSaveSendsNothing() async throws {
        let rig = try Rig(); defer { rig.cleanup() }
        rig.protect.setFailing(true)
        let outcome = await rig.share()
        #expect(outcome == .couldNotSave)
        #expect(outcome.message == ShareText.couldNotSave)
        #expect(outcome.isProblem)
        #expect(rig.transport.requests.isEmpty, "a link is never sent without the app knowing of it")
        #expect(rig.files.inboxNames().isEmpty)
        #expect(rig.sink.entries.map(\.message) == ["shared link could not be saved"])
    }

    // MARK: Across every outcome

    @Test func messagesAreShareTexts() {
        #expect(ShareOutcome.sent.message == ShareText.sent)
        #expect(ShareOutcome.saved(.unreachable).message == ShareText.savedUnreachable)
        #expect(ShareOutcome.saved(.tokenRejected).message == ShareText.savedTokenRejected)
        #expect(ShareOutcome.saved(.earmarkTooOld).message == ShareText.savedEarmarkTooOld)
        #expect(ShareOutcome.saved(.other).message == ShareText.savedOther)
        #expect(ShareOutcome.refused(detail: "Nope.").message == "Nope.")
        #expect(ShareOutcome.notSetUp.message == ShareText.notSetUp)
        #expect(ShareOutcome.couldNotSave.message == ShareText.couldNotSave)
        #expect(ShareSaveReason.allCases.count == 4)
        for reason in ShareSaveReason.allCases {
            #expect(ShareText.all.contains(ShareOutcome.saved(reason).message))
            #expect(!ShareOutcome.saved(reason).isProblem)
        }
        #expect(!ShareOutcome.sent.isProblem)
    }

    /// One scripted answer per outcome kind; each runs a whole share.
    private func everyOutcome() async throws -> [(ShareOutcome, Rig)] {
        var runs: [(ShareOutcome, Rig)] = []
        func run(_ prepare: (Rig) -> Void, text: String? = Self.link) async throws {
            let rig = try Rig()
            prepare(rig)
            runs.append((await rig.share(text), rig))
        }
        try await run { $0.transport.enqueue(JobScript.accepted()) }
        try await run { $0.transport.enqueue(failure: Offline()) }
        try await run { $0.transport.enqueue(JobScript.error(401, "no")) }
        try await run { $0.transport.enqueue(JobScript.error(404, "no")) }
        try await run { $0.transport.enqueue(JobScript.error(500, "no")) }
        try await run { $0.transport.enqueue(JobScript.error(422, "This is a channel page.")) }
        try await run({ _ in }, text: nil)
        try await run({ _ in }, text: "ftp://example.invalid")
        try await run { $0.protect.setFailing(true) }
        try await run { _ in }   // no answer scripted: the fake throws, which is "unreachable"
        return runs
    }

    @Test func atMostOneRequest() async throws {
        let runs = try await everyOutcome()
        defer { runs.forEach { $0.1.cleanup() } }
        #expect(runs.count == 10)
        for (outcome, rig) in runs {
            let requests = rig.transport.requests
            #expect(requests.count <= 1, Comment(rawValue: "\(outcome)"))
            for request in requests {
                #expect(request.method == .post)
                #expect(request.url.path == "/v1/links")
            }
        }
        #expect(runs.filter { $0.1.transport.requests.count == 1 }.count == 7)
    }

    @Test func tokenNeverReachesTheInbox() async throws {
        let runs = try await everyOutcome()
        defer { runs.forEach { $0.1.cleanup() } }
        var sawFile = false
        for (outcome, rig) in runs {
            for name in rig.files.inboxNames() {
                sawFile = true
                let stem = String(name.dropLast(".json".count))
                #expect(name.hasSuffix(".json") && stem.count == 36 && UUID(uuidString: stem) != nil,
                        Comment(rawValue: "unexpected name in the inbox after \(outcome)"))
                let data = try #require(rig.files.read(name))
                #expect(!String(decoding: data, as: UTF8.self).contains(TestEnv.tokenText))
                let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(Set(object.keys) == ["id", "initial_prompt", "job_id", "language", "schema", "shared_at", "url"])
            }
        }
        #expect(sawFile)
    }

    @Test func logsHoldNoLinkHostOrServer() async throws {
        let runs = try await everyOutcome()
        defer { runs.forEach { $0.1.cleanup() } }
        let forbidden = [Self.link, "youtu.be", "k3Jx9Qp2LmA", "earmark.example.invalid", "example.invalid",
                         "This is a channel page.", TestEnv.tokenText, "https://", "http://"]
        var lines = 0
        for (_, rig) in runs {
            for entry in rig.sink.entries {
                lines += 1
                for word in forbidden {
                    #expect(!entry.message.contains(word), Comment(rawValue: entry.message))
                }
            }
        }
        #expect(lines >= 8)
    }
}
