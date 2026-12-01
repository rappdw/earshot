import Foundation
import Testing
import EarshotCore

struct TokenRejectionWatchTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func bump() { lock.withLock { value += 1 } }
    }

    private func request(authorized: Bool) -> HTTPRequest {
        var headers = HTTPHeaders()
        if authorized { headers["Authorization"] = "Bearer \(TestEnv.tokenText)" }
        return HTTPRequest(method: .get, url: URL(string: "https://earmark.example.invalid/v1/whoami")!, headers: headers)
    }

    private func watch(_ transport: FakeTransport, _ counter: Counter) -> TokenRejectionWatch {
        TokenRejectionWatch(wrapping: transport, onRejected: { counter.bump() })
    }

    @Test func authorized401Reports() async throws {
        let t = FakeTransport()
        let answer = HTTPResponse.json(401, "{\"detail\": \"no\"}")
        t.enqueue(answer)
        let counter = Counter()
        let response = try await watch(t, counter).send(request(authorized: true))
        #expect(response == answer)
        #expect(counter.count == 1)
        #expect(t.requests.count == 1)
    }

    @Test func unauthenticated401Ignored() async throws {
        let t = FakeTransport()
        t.enqueue(status: 401)
        let counter = Counter()
        let response = try await watch(t, counter).send(request(authorized: false))
        #expect(response.status == 401)
        #expect(counter.count == 0)
    }

    @Test(arguments: [200, 403, 404, 500, 503])
    func otherStatusesIgnored(_ status: Int) async throws {
        let t = FakeTransport()
        t.enqueue(status: status)
        let counter = Counter()
        let response = try await watch(t, counter).send(request(authorized: true))
        #expect(response.status == status)
        #expect(counter.count == 0)
    }

    @Test func errorsPassThrough() async {
        let t = FakeTransport()
        t.enqueue(failure: URLError(.notConnectedToInternet))
        let counter = Counter()
        let w = watch(t, counter)
        let req = request(authorized: true)
        let thrown = await TestEnv.thrown { try await w.send(req) }
        #expect((thrown as? URLError)?.code == .notConnectedToInternet)
        #expect(counter.count == 0)
    }

    @Test func reportCompletesBeforeReturn() async throws {
        let t = FakeTransport()
        t.enqueue(status: 401)
        let counter = Counter()
        let seen = Counter()
        let w = TokenRejectionWatch(wrapping: t, onRejected: {
            counter.bump()
            // The report is still running; the response has not been returned.
            #expect(seen.count == 0)
        })
        _ = try await w.send(request(authorized: true))
        seen.bump()
        #expect(counter.count == 1)
    }

    @Test func earmarkErrorIsTokenRejection() {
        #expect(EarmarkError(status: 401, detail: "x", reason: .unauthorized).isTokenRejection)
        #expect(!EarmarkError(status: 404, detail: "x", reason: .notFound).isTokenRejection)
        #expect(!EarmarkError(status: nil, detail: "x", reason: .noResponse).isTokenRejection)
    }
}
