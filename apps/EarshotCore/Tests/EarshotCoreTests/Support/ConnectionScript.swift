import Foundation
import Testing
import EarshotCore

/// Builders for earmark's answers to the connection check.
enum ConnectionScript {
    static let probeID = JobID("0123456789abcdef0123456789abcdef")!

    /// 200 {"status": "ok"}.
    static func healthy() -> HTTPResponse { .json(200, "{\"status\": \"ok\"}") }

    static func health(_ status: Int, body: String) -> HTTPResponse { .json(status, body) }

    static func check(_ transport: FakeTransport) -> ConnectionCheck {
        ConnectionCheck(transport: transport, makeProbeID: { ConnectionScript.probeID })
    }

    /// Every request was a GET with no body.
    static func assertOnlyGets(_ transport: FakeTransport, sourceLocation: SourceLocation = #_sourceLocation) {
        for sent in transport.sent {
            #expect(sent.request.method == .get, sourceLocation: sourceLocation)
            #expect(sent.request.body == .none, sourceLocation: sourceLocation)
            #expect(sent.body == nil, sourceLocation: sourceLocation)
        }
    }

    /// "GET /path" for each request.
    static func lines(_ transport: FakeTransport) -> [String] {
        transport.requests.map { "\($0.method.rawValue) \($0.url.path)" }
    }
}
