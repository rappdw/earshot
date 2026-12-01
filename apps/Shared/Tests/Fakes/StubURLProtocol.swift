import Foundation
import Synchronization

/// A URLProtocol that answers from a table keyed by host. No sockets: a
/// request to a host under example.invalid never leaves the process, and one
/// with no registered handler fails. Each test registers its own host and
/// unregisters it at the end.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Behavior: Sendable {
        case answer(status: Int, headers: [String: String] = [:], body: Data = Data())
        case fail(any Error)
        /// Never answers; the request ends when it is cancelled.
        case hang
    }

    struct Recorded: Sendable {
        let url: URL
        let method: String
        let headers: [String: String]
        let body: Data

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    typealias Handler = @Sendable (Recorded) -> Behavior

    private struct Table {
        var handlers: [String: Handler] = [:]
        var recorded: [String: [Recorded]] = [:]
        var started: [String: AsyncStream<Void>.Continuation] = [:]
    }

    private static let table = Mutex(Table())

    /// Registers `handler` for `host`. The stream yields once each time a
    /// request for the host has been recorded and is about to be answered, so a
    /// test can cancel after loading began without sleeping.
    static func register(host: String, handler: @escaping Handler) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        table.withLock {
            $0.handlers[host] = handler
            $0.recorded[host] = []
            $0.started[host] = continuation
        }
        return stream
    }

    static func unregister(host: String) {
        let continuation = table.withLock { t -> AsyncStream<Void>.Continuation? in
            t.handlers[host] = nil
            t.recorded[host] = nil
            return t.started.removeValue(forKey: host)
        }
        continuation?.finish()
    }

    /// Every request seen for the host, in order, with its body bytes.
    static func requests(host: String) -> [Recorded] {
        table.withLock { $0.recorded[host] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".invalid") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        let host = request.url?.host ?? ""
        let recorded = Recorded(url: request.url ?? URL(fileURLWithPath: "/"),
                                method: request.httpMethod ?? "GET",
                                headers: request.allHTTPHeaderFields ?? [:],
                                body: Self.readBody(of: request))
        let (handler, started) = Self.table.withLock { t -> (Handler?, AsyncStream<Void>.Continuation?) in
            t.recorded[host, default: []].append(recorded)
            return (t.handlers[host], t.started[host])
        }
        started?.yield(())
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        switch handler(recorded) {
        case .answer(let status, let headers, let body):
            let response = HTTPURLResponse(url: recorded.url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .fail(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .hang:
            break
        }
    }

    override func stopLoading() {}

    private static func readBody(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
