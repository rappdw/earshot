import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

/// What the uploader reported, in order.
private final class Recorder: @unchecked Sendable {
    struct Done: Sendable {
        let description: String?
        let outcome: BackgroundUploader.Outcome
    }

    private let lock = NSLock()
    private var done: [Done] = []
    private var events: [String] = []

    func finish(_ description: String?, _ outcome: BackgroundUploader.Outcome) {
        lock.withLock { done.append(Done(description: description, outcome: outcome)) }
    }

    func note(_ event: String) { lock.withLock { events.append(event) } }

    var finished: [Done] { lock.withLock { done } }
    var order: [String] { lock.withLock { events } }
}

private actor Gate {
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

@Suite(.serialized) struct BackgroundUploaderTests {
    private func makeUploader(_ recorder: Recorder, identifier: String = "earshot.tests.\(UUID().uuidString)",
                              gate: Gate? = nil) -> BackgroundUploader {
        BackgroundUploader(
            identifier: identifier,
            configuration: URLSessionTransport.makeConfiguration(protocolClasses: [StubURLProtocol.self]),
            progress: { _, _, _ in },
            completion: { description, outcome in
                recorder.note("handler started")
                recorder.finish(description, outcome)
                if let gate { await gate.wait() }
                recorder.note("handler finished")
            })
    }

    private func target(_ name: String) -> URL { URL(string: "https://\(name).earmark.example.invalid/v1/up")! }

    private func response(_ status: Int, _ url: URL) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    // MARK: configuration and start

    @Test func backgroundConfigurationUploadsOnAnyNetwork() {
        let configuration = BackgroundUploader.makeBackgroundConfiguration(identifier: "earshot.tests.config")
        #expect(configuration.identifier == "earshot.tests.config")
        #expect(configuration.isDiscretionary == false)
        #expect(configuration.allowsCellularAccess)
        #expect(configuration.allowsExpensiveNetworkAccess)
        #expect(configuration.allowsConstrainedNetworkAccess)
        #if os(iOS)
        #expect(configuration.sessionSendsLaunchEvents)
        #endif
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.httpCookieAcceptPolicy == .never)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(BackgroundUploader.defaultIdentifier == "earshot.uploads")
    }

    @Test func startSetsTaskDescription() async throws {
        let host = "start.earmark.example.invalid"
        let started = StubURLProtocol.register(host: host) { _ in .hang }
        defer { StubURLProtocol.unregister(host: host) }
        let body = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-test-\(UUID().uuidString)")
        try body.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let uploader = makeUploader(Recorder())
        defer { uploader.session.invalidateAndCancel() }
        var request = URLRequest(url: target("start"))
        request.httpMethod = "POST"
        uploader.start(request, bodyFile: file, taskDescription: "earshot-upload/1 {\"probe\":true}")

        var events = started.makeAsyncIterator()
        _ = await events.next()
        let running = await uploader.runningTaskDescriptions()
        #expect(running == ["earshot-upload/1 {\"probe\":true}"])
        let seen = try #require(StubURLProtocol.requests(host: host).first)
        #expect(seen.method == "POST")
        #expect(seen.body == body)
    }

    // MARK: completion

    @Test func completionDeliversAnswerAndBody() async throws {
        let recorder = Recorder()
        let uploader = makeUploader(recorder)
        defer { uploader.session.invalidateAndCancel() }
        let url = target("answer")
        let task = uploader.session.dataTask(with: url)
        task.taskDescription = "ticket-a"
        let delegate = uploader.delegate

        delegate.urlSession(uploader.session, dataTask: task, didReceive: response(202, url)) { _ in }
        delegate.urlSession(uploader.session, dataTask: task, didReceive: Data("{\"job".utf8))
        delegate.urlSession(uploader.session, dataTask: task, didReceive: Data("_id\":\"x\"}".utf8))
        delegate.urlSession(uploader.session, task: task, didCompleteWithError: nil)
        await uploader.drain()

        let finished = try #require(recorder.finished.first)
        #expect(recorder.finished.count == 1)
        #expect(finished.description == "ticket-a")
        guard case .answer(let answer) = finished.outcome else { Issue.record("not an answer"); return }
        #expect(answer.status == 202)
        #expect(answer.body == Data("{\"job_id\":\"x\"}".utf8))
    }

    @Test func completionDeliversFailure() async throws {
        let recorder = Recorder()
        let uploader = makeUploader(recorder)
        defer { uploader.session.invalidateAndCancel() }
        let task = uploader.session.dataTask(with: target("failure"))
        task.taskDescription = "ticket-b"
        uploader.delegate.urlSession(uploader.session, task: task,
                                     didCompleteWithError: URLError(.networkConnectionLost))
        await uploader.drain()

        let finished = try #require(recorder.finished.first)
        #expect(finished.description == "ticket-b")
        guard case .failure(let error) = finished.outcome else { Issue.record("not a failure"); return }
        #expect((error as? URLError)?.code == .networkConnectionLost)
    }

    @Test func bodyIsCappedAtOneMebibyte() async throws {
        let recorder = Recorder()
        let uploader = makeUploader(recorder)
        defer { uploader.session.invalidateAndCancel() }
        let url = target("capped")
        let task = uploader.session.dataTask(with: url)
        let chunk = Data(repeating: 0x61, count: 700 * 1024)
        uploader.delegate.urlSession(uploader.session, dataTask: task, didReceive: response(202, url)) { _ in }
        uploader.delegate.urlSession(uploader.session, dataTask: task, didReceive: chunk)
        uploader.delegate.urlSession(uploader.session, dataTask: task, didReceive: chunk)
        uploader.delegate.urlSession(uploader.session, dataTask: task, didReceive: chunk)
        uploader.delegate.urlSession(uploader.session, task: task, didCompleteWithError: nil)
        await uploader.drain()

        let finished = try #require(recorder.finished.first)
        guard case .answer(let answer) = finished.outcome else { Issue.record("not an answer"); return }
        #expect(BackgroundUploadDelegate.maxBodyBytes == 1 << 20)
        #expect(answer.body.count == 1 << 20)
    }

    @Test func systemCompletionRunsAfterHandlers() async {
        let recorder = Recorder()
        let gate = Gate()
        let uploader = makeUploader(recorder, gate: gate)
        defer { uploader.session.invalidateAndCancel() }
        let task = uploader.session.dataTask(with: target("system"))

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let accepted = uploader.handleEvents(forSessionIdentifier: uploader.identifier) {
                recorder.note("system completion")
                done.resume()
            }
            #expect(accepted)
            uploader.delegate.urlSession(uploader.session, task: task,
                                         didCompleteWithError: URLError(.networkConnectionLost))
            uploader.delegate.urlSessionDidFinishEvents(forBackgroundURLSession: uploader.session)
            Task { await gate.open() }
        }
        #expect(recorder.order == ["handler started", "handler finished", "system completion"])
    }

    @Test func handleEventsMatchesOnlyOwnIdentifier() {
        let uploader = makeUploader(Recorder(), identifier: "earshot.tests.mine")
        defer { uploader.session.invalidateAndCancel() }
        #expect(uploader.handleEvents(forSessionIdentifier: "earshot.tests.mine") {})
        #expect(!uploader.handleEvents(forSessionIdentifier: "earshot.tests.other") {})
        #expect(!uploader.handleEvents(forSessionIdentifier: "") {})
    }

    @Test func outcomeMapping() {
        let url = target("outcome")
        let http = response(409, url)
        let body = Data("b".utf8)

        guard case .failure(let error) = BackgroundUploader.outcome(response: http, body: body,
                                                                    error: URLError(.timedOut)) else {
            Issue.record("an error must win over a response"); return
        }
        #expect((error as? URLError)?.code == .timedOut)

        guard case .answer(let answer) = BackgroundUploader.outcome(response: http, body: body, error: nil) else {
            Issue.record("expected an answer"); return
        }
        #expect(answer.status == 409)
        #expect(answer.body == body)

        let plain = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        guard case .failure(let notHTTP) = BackgroundUploader.outcome(response: plain, body: body, error: nil) else {
            Issue.record("a non-HTTP response must fail"); return
        }
        #expect((notHTTP as? URLError)?.code == .badServerResponse)

        guard case .failure(let none) = BackgroundUploader.outcome(response: nil, body: body, error: nil) else {
            Issue.record("no response must fail"); return
        }
        #expect((none as? URLError)?.code == .badServerResponse)
    }
}
