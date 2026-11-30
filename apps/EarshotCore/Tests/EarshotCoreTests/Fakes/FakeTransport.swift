import Foundation
import EarshotCore

/// Records every request and answers from a script. Never touches the network.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    /// One recorded request, with the body bytes captured at send time.
    struct Sent: Sendable { let request: HTTPRequest; let body: Data? }

    /// Thrown when a request arrives with nothing scripted.
    struct Unscripted: Error, CustomStringConvertible {
        let method: HTTPMethod
        let url: URL
        var description: String { "unscripted request: \(method.rawValue) \(url.absoluteString)" }
    }

    private enum Answer {
        case response(HTTPResponse)
        case failure(any Error)
    }

    private let lock = NSLock()
    private var queue: [Answer] = []
    private var handler: (@Sendable (HTTPRequest) throws -> HTTPResponse)?
    private var log: [Sent] = []

    init() {}

    /// Queues an answer, used first-in first-out, one per request.
    func enqueue(_ response: HTTPResponse) {
        lock.withLock { queue.append(.response(response)) }
    }

    /// Queues a response built from its parts.
    func enqueue(status: Int, headers: HTTPHeaders = HTTPHeaders(), body: Data = Data()) {
        enqueue(HTTPResponse(status: status, headers: headers, body: body))
    }

    /// Queues a failure: the next send that reaches it throws `failure`.
    func enqueue(failure: any Error) {
        lock.withLock { queue.append(.failure(failure)) }
    }

    /// Answers requests when the queue is empty. Without one, an empty queue
    /// throws `Unscripted`.
    func setHandler(_ handler: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse) {
        lock.withLock { self.handler = handler }
    }

    /// Every request sent, in order, with its body captured at send time.
    var sent: [Sent] { lock.withLock { log } }
    /// The requests alone, in order.
    var requests: [HTTPRequest] { sent.map(\.request) }
    /// Scripted answers not yet used.
    var pendingCount: Int { lock.withLock { queue.count } }

    /// Records the request (reading a `.file` body now, since a later step
    /// deletes the file after sending), then returns or throws the next answer.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let captured: Data?
        switch request.body {
        case .none: captured = nil
        case .bytes(let data): captured = data
        case .file(let url): captured = try? Data(contentsOf: url)
        }
        let (answer, fallback): (Answer?, (@Sendable (HTTPRequest) throws -> HTTPResponse)?) = lock.withLock {
            log.append(Sent(request: request, body: captured))
            return (queue.isEmpty ? nil : queue.removeFirst(), handler)
        }
        if let answer {
            switch answer {
            case .response(let response): return response
            case .failure(let error): throw error
            }
        }
        if let fallback { return try fallback(request) }
        throw Unscripted(method: request.method, url: request.url)
    }
}

extension HTTPResponse {
    /// A response with `Content-Type: application/json` and `body` as UTF-8.
    static func json(_ status: Int, _ body: String, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        var headers = headers
        headers["Content-Type"] = "application/json"
        return HTTPResponse(status: status, headers: headers, body: Data(body.utf8))
    }
}
