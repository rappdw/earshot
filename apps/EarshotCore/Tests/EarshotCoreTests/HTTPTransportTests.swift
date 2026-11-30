import Foundation
import Testing
import EarshotCore

struct HTTPTransportTests {
    let url = URL(string: "https://earmark.example.invalid/v1/jobs")!

    @Test func requestCarriesMethodURLHeadersBodyAndTimeout() {
        let r = HTTPRequest(method: .post, url: url, headers: ["Authorization": "Bearer test-token"],
                            body: .bytes(Data([1, 2])), timeout: 600)
        #expect(r.method == .post)
        #expect(r.url == url)
        #expect(r.headers["authorization"] == "Bearer test-token")
        #expect(r.body == .bytes(Data([1, 2])))
        #expect(r.timeout == 600)
    }

    @Test func requestDefaultsToNoBodyAndNoTimeout() {
        let r = HTTPRequest(method: .get, url: url)
        #expect(r.body == .none)
        #expect(r.timeout == nil)
        #expect(r.headers.isEmpty)
    }

    @Test func responseCarriesStatusHeadersAndBody() {
        let r = HTTPResponse(status: 503, headers: ["Retry-After": "7"], body: Data("x".utf8))
        #expect(r.status == 503)
        #expect(r.headers["retry-after"] == "7")
        #expect(r.body == Data("x".utf8))
        #expect(HTTPResponse(status: 200).body.isEmpty)
    }

    @Test func bodyCasesAreDistinct() {
        let f = URL(fileURLWithPath: "/tmp/a")
        #expect(HTTPBody.none != .bytes(Data()))
        #expect(HTTPBody.bytes(Data()) != .file(f))
        #expect(HTTPBody.none != .file(f))
        #expect(HTTPBody.file(f) == .file(URL(fileURLWithPath: "/tmp/a")))
        #expect(HTTPBody.file(f) != .file(URL(fileURLWithPath: "/tmp/b")))
    }

    @Test func fakeRecordsRequestsInOrder() async throws {
        let t = FakeTransport()
        t.enqueue(status: 200)
        t.enqueue(status: 200)
        _ = try await t.send(HTTPRequest(method: .get, url: url))
        _ = try await t.send(HTTPRequest(method: .post, url: url, body: .bytes(Data("hi".utf8))))
        #expect(t.requests.map(\.method) == [.get, .post])
        #expect(t.sent[0].body == nil)
        #expect(t.sent[1].body == Data("hi".utf8))
    }

    @Test func fakeAnswersFromQueueInOrder() async throws {
        let t = FakeTransport()
        t.enqueue(status: 201)
        t.enqueue(HTTPResponse(status: 202))
        #expect(t.pendingCount == 2)
        #expect(try await t.send(HTTPRequest(method: .get, url: url)).status == 201)
        #expect(t.pendingCount == 1)
        #expect(try await t.send(HTTPRequest(method: .get, url: url)).status == 202)
        #expect(t.pendingCount == 0)
    }

    @Test func fakeThrowsScriptedFailure() async throws {
        struct Boom: Error {}
        let t = FakeTransport()
        t.enqueue(failure: Boom())
        t.enqueue(status: 200)
        await #expect(throws: Boom.self) { try await t.send(HTTPRequest(method: .get, url: url)) }
        #expect(try await t.send(HTTPRequest(method: .get, url: url)).status == 200)
        #expect(t.requests.count == 2)
    }

    @Test func fakeUsesHandlerWhenQueueEmpty() async throws {
        let t = FakeTransport()
        t.setHandler { HTTPResponse(status: $0.method == .get ? 200 : 405) }
        t.enqueue(status: 418)
        #expect(try await t.send(HTTPRequest(method: .get, url: url)).status == 418)
        #expect(try await t.send(HTTPRequest(method: .get, url: url)).status == 200)
        #expect(try await t.send(HTTPRequest(method: .delete, url: url)).status == 405)
    }

    @Test func fakeThrowsUnscriptedWhenNothingScripted() async {
        let t = FakeTransport()
        await #expect(throws: FakeTransport.Unscripted.self) {
            try await t.send(HTTPRequest(method: .head, url: url))
        }
        #expect(t.requests.count == 1)
    }

    @Test func fakeCapturesFileBodyAtSendTime() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)")
        try Data("audio".utf8).write(to: file)
        let t = FakeTransport()
        t.enqueue(status: 200)
        _ = try await t.send(HTTPRequest(method: .post, url: url, body: .file(file)))
        try FileManager.default.removeItem(at: file)
        #expect(t.sent[0].body == Data("audio".utf8))
        #expect(t.sent[0].request.body == .file(file))

        t.enqueue(status: 200)
        _ = try await t.send(HTTPRequest(method: .post, url: url, body: .file(file)))
        #expect(t.sent[1].body == nil)
    }

    @Test func fakeReturnsErrorStatusesWithoutThrowing() async throws {
        let t = FakeTransport()
        t.enqueue(.json(404, #"{"detail": "job not found"}"#))
        let r = try await t.send(HTTPRequest(method: .get, url: url))
        #expect(r.status == 404)
        #expect(r.headers["content-type"] == "application/json")
        #expect(String(decoding: r.body, as: UTF8.self) == #"{"detail": "job not found"}"#)
    }
}
