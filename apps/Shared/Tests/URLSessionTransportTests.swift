import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) struct URLSessionTransportTests {
    private static let token = "test-token-not-real-0001"

    private func hostName(_ name: String) -> String { "\(name).earmark.example.invalid" }

    private func url(_ host: String, _ path: String = "/v1/test") -> URL {
        URL(string: "https://\(host)\(path)")!
    }

    private func transport() -> URLSessionTransport {
        URLSessionTransport(protocolClasses: [StubURLProtocol.self])
    }

    private func tempFile(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-test-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }

    private func request(_ host: String, method: String = "GET", path: String = "/v1/test",
                         headers: [(name: String, value: String)] = []) -> URLRequest {
        URLSessionTransport.urlRequest(method: method, url: url(host, path), headers: headers, timeout: nil)
    }

    // MARK: bodies

    @Test func streamsFileBody() async throws {
        let host = hostName("file-body")
        _ = StubURLProtocol.register(host: host) { _ in .answer(status: 202, body: Data("ok".utf8)) }
        defer { StubURLProtocol.unregister(host: host) }
        var bytes = Data(count: 3 * 1024 * 1024)
        for index in bytes.indices { bytes[index] = UInt8(truncatingIfNeeded: index &* 31 &+ index >> 8) }
        let file = try tempFile(bytes)
        defer { try? FileManager.default.removeItem(at: file) }

        let answer = try await transport().perform(
            request(host, method: "POST", path: "/v1/transcriptions", headers: [
                (name: "Authorization", value: "Bearer \(Self.token)"),
                (name: "Content-Type", value: "multipart/form-data; boundary=x"),
                (name: "Content-Length", value: "1"),
            ]), body: .file(file))

        #expect(answer.status == 202)
        #expect(answer.body == Data("ok".utf8))
        let seen = try #require(StubURLProtocol.requests(host: host).first)
        #expect(seen.method == "POST")
        #expect(seen.body == bytes)
        #expect(seen.header("Authorization") == "Bearer \(Self.token)")
        #expect(seen.header("Content-Type") == "multipart/form-data; boundary=x")
        #expect(seen.header("Content-Length") != "1")
    }

    @Test func sendsMethodHeadersAndBytes() async throws {
        let host = hostName("data-body")
        _ = StubURLProtocol.register(host: host) { _ in .answer(status: 200, headers: ["X-Reply": "yes"]) }
        defer { StubURLProtocol.unregister(host: host) }
        let payload = Data("{\"a\":1}".utf8)
        let answer = try await transport().perform(
            request(host, method: "POST", headers: [(name: "Content-Type", value: "application/json")]),
            body: .data(payload))
        #expect(answer.status == 200)
        #expect(answer.headers.contains(HTTPAnswer.Field(name: "X-Reply", value: "yes")))
        let seen = try #require(StubURLProtocol.requests(host: host).first)
        #expect(seen.method == "POST")
        #expect(seen.body == payload)
        #expect(seen.header("Content-Type") == "application/json")
        #expect(seen.url == url(host))
    }

    // MARK: caching and cookies

    @Test func configurationHasNoCacheCookiesOrCredentials() {
        let configuration = URLSessionTransport.makeConfiguration()
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.httpCookieAcceptPolicy == .never)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.waitsForConnectivity == false)
        #expect(configuration.tlsMinimumSupportedProtocolVersion == .TLSv12)
        #expect(configuration.identifier == nil)
        let stubbed = URLSessionTransport.makeConfiguration(protocolClasses: [StubURLProtocol.self])
        #expect(stubbed.protocolClasses?.first == StubURLProtocol.self)
    }

    @Test func doesNotCacheResponses() async throws {
        let host = hostName("no-cache")
        _ = StubURLProtocol.register(host: host) { _ in
            .answer(status: 200, headers: ["Cache-Control": "max-age=3600"], body: Data("x".utf8))
        }
        defer { StubURLProtocol.unregister(host: host) }
        let transport = transport()
        _ = try await transport.perform(request(host), body: .none)
        _ = try await transport.perform(request(host), body: .none)
        #expect(StubURLProtocol.requests(host: host).count == 2)
    }

    @Test func urlRequestIgnoresLocalCache() {
        let built = request(hostName("cache-policy"))
        #expect(built.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test func doesNotStoreOrSendCookies() async throws {
        let host = hostName("no-cookies")
        _ = StubURLProtocol.register(host: host) { seen in
            seen.url.path == "/set"
                ? .answer(status: 200, headers: ["Set-Cookie": "session=abc; Path=/"])
                : .answer(status: 200)
        }
        defer { StubURLProtocol.unregister(host: host) }
        let transport = transport()
        _ = try await transport.perform(request(host, path: "/set"), body: .none)
        _ = try await transport.perform(request(host, path: "/read"), body: .none)
        let second = try #require(StubURLProtocol.requests(host: host).last)
        #expect(second.url.path == "/read")
        #expect(second.header("Cookie") == nil)
    }

    @Test func urlRequestDoesNotHandleCookies() {
        #expect(request(hostName("cookie-flag")).httpShouldHandleCookies == false)
    }

    // MARK: contract

    @Test func errorStatusIsReturnedNotThrown() async throws {
        let host = hostName("error-status")
        _ = StubURLProtocol.register(host: host) { _ in
            .answer(status: 401, headers: ["Content-Type": "application/json"], body: Data("{\"detail\":\"no\"}".utf8))
        }
        defer { StubURLProtocol.unregister(host: host) }
        let answer = try await transport().perform(request(host), body: .none)
        #expect(answer.status == 401)
        #expect(answer.body == Data("{\"detail\":\"no\"}".utf8))
    }

    @Test func tlsFailurePassesThroughUnchanged() async {
        let host = hostName("tls-failure")
        _ = StubURLProtocol.register(host: host) { _ in .fail(URLError(.serverCertificateUntrusted)) }
        defer { StubURLProtocol.unregister(host: host) }
        do {
            _ = try await transport().perform(request(host), body: .none)
            Issue.record("expected a failure")
        } catch let error as URLError {
            #expect(error.errorCode == -1202)
            #expect(error.code == .serverCertificateUntrusted)
        } catch {
            Issue.record("expected a URLError, got \(type(of: error))")
        }
    }

    @Test func cancellationThrowsCancellationError() async {
        let host = hostName("cancel")
        let started = StubURLProtocol.register(host: host) { _ in .hang }
        defer { StubURLProtocol.unregister(host: host) }
        let transport = transport()
        let target = request(host)
        let task = Task { try await transport.perform(target, body: .none) }
        var events = started.makeAsyncIterator()
        _ = await events.next()
        task.cancel()
        let result = await task.result
        switch result {
        case .success: Issue.record("expected cancellation")
        case .failure(let error): #expect(error is CancellationError)
        }
    }

    @Test func refusesEveryRedirect() async {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url(hostName("redirect-from")))
        let target = url(hostName("redirect-to"))
        let response = HTTPURLResponse(url: url(hostName("redirect-from")), statusCode: 302,
                                       httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
        let delegate = NoRedirectDelegate()
        let answer: URLRequest?? = await withCheckedContinuation { continuation in
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                newRequest: URLRequest(url: target)) { continuation.resume(returning: .some($0)) }
        }
        #expect(answer == .some(nil))
    }

    @Test func urlRequestDropsContentLength() {
        let built = request(hostName("length"), method: "POST", headers: [
            (name: "Content-Length", value: "10"),
            (name: "content-length", value: "11"),
            (name: "CONTENT-LENGTH", value: "12"),
            (name: "Accept", value: "application/json"),
        ])
        #expect(built.value(forHTTPHeaderField: "Content-Length") == nil)
        #expect(built.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test func urlRequestKeepsOtherHeadersInOrder() {
        let built = URLSessionTransport.urlRequest(
            method: "POST", url: url(hostName("headers")),
            headers: [(name: "Authorization", value: "Bearer \(Self.token)"),
                      (name: "Accept", value: "application/json"),
                      (name: "X-Twice", value: "one"),
                      (name: "X-Twice", value: "two")],
            timeout: nil)
        #expect(built.httpMethod == "POST")
        #expect(built.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)")
        #expect(built.value(forHTTPHeaderField: "Accept") == "application/json")
        let twice = built.value(forHTTPHeaderField: "X-Twice") ?? ""
        #expect(twice.hasPrefix("one") && twice.hasSuffix("two"))
    }

    @Test func urlRequestTimeoutComesFromRequest() {
        let target = url(hostName("timeout"))
        #expect(URLSessionTransport.urlRequest(method: "GET", url: target, headers: [], timeout: 20)
            .timeoutInterval == 20)
        #expect(URLSessionTransport.urlRequest(method: "GET", url: target, headers: [], timeout: nil)
            .timeoutInterval == 60)
    }

    @Test func answerHeadersAreSorted() {
        let response = HTTPURLResponse(url: url(hostName("sorted")), statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["b-header": "2", "A-Header": "1", "C-Header": "3"])!
        let fields = URLSessionTransport.answerHeaders(response)
        #expect(fields.map { $0.name.lowercased() } == ["a-header", "b-header", "c-header"])
        #expect(fields.map(\.value) == ["1", "2", "3"])
    }
}
