import Foundation
import Testing
import EarshotCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ConnectionCheckTests {
    private typealias S = ConnectionScript

    private func run(_ t: FakeTransport, endpoint: EarmarkEndpoint = TestEnv.endpoint) async throws -> ConnectionCheckResult {
        try await S.check(t).run(endpoint: endpoint, token: TestEnv.token)
    }

    private func transport(_ answers: HTTPResponse...) -> FakeTransport {
        let t = FakeTransport()
        for a in answers { t.enqueue(a) }
        return t
    }

    @Test func acceptedWithWhoami() async throws {
        let t = transport(S.healthy(), CallScript.whoami("1.3"))
        let result = try await run(t)
        #expect(S.lines(t) == ["GET /healthz", "GET /v1/whoami"])
        #expect(result == .accepted(ConnectionInfo(label: "alex", apiVersion: EarmarkAPIVersion(major: 1, minor: 3),
                                                   hasWhoami: true)))
    }

    @Test func healthzCarriesNoToken() async throws {
        let t = transport(S.healthy(), CallScript.whoami("1.3"))
        _ = try await run(t)
        let first = t.requests[0], second = t.requests[1]
        #expect(first.headers["Authorization"] == nil)
        #expect(first.headers["Accept"] == "application/json")
        #expect(first.headers.fields.count == 1)
        #expect(first.timeout == ConnectionCheck.healthTimeout)
        #expect(second.headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
    }

    @Test func routesUnderPathPrefix() async throws {
        let endpoint = try #require(EarmarkEndpoint(string: "https://earmark.example.invalid/earmark"))
        let t = transport(S.healthy(), CallScript.whoami("1.3"))
        _ = try await run(t, endpoint: endpoint)
        #expect(S.lines(t) == ["GET /earmark/healthz", "GET /earmark/v1/whoami"])
    }

    static let unreachable: [any Error] = [
        URLError(.cannotFindHost), URLError(.timedOut), URLError(.notConnectedToInternet),
        URLError(.cancelled), NSError(domain: "x", code: 1),
    ]

    @Test(arguments: unreachable.indices) func cannotReach(_ index: Int) async throws {
        let t = FakeTransport()
        t.enqueue(failure: Self.unreachable[index])
        #expect(try await run(t) == .failed(.cannotReach))
        #expect(t.requests.count == 1)
    }

    @Test func noResponseAfterHealthIsCannotReach() async throws {
        let t = FakeTransport()
        t.enqueue(S.healthy())
        t.enqueue(failure: URLError(.serverCertificateUntrusted))
        #expect(try await run(t) == .failed(.cannotReach))
    }

    static let tlsErrors: [any Error] = [
        URLError(.secureConnectionFailed), URLError(.serverCertificateHasBadDate),
        URLError(.serverCertificateUntrusted), URLError(.serverCertificateHasUnknownRoot),
        URLError(.serverCertificateNotYetValid), URLError(.clientCertificateRejected),
        URLError(.clientCertificateRequired), NSError(domain: NSURLErrorDomain, code: -1202)]

    @Test(arguments: tlsErrors.indices) func tlsFailure(_ index: Int) async throws {
        let t = FakeTransport()
        t.enqueue(failure: Self.tlsErrors[index])
        #expect(try await run(t) == .failed(.tlsFailure))
        #expect(t.requests.count == 1)
    }

    @Test func tlsClassifier() {
        for error in [URLError(.timedOut), URLError(.cannotFindHost), URLError(.cannotConnectToHost),
                      URLError(.cancelled)] {
            #expect(!ConnectionCheck.isTLSFailure(error))
        }
        #expect(!ConnectionCheck.isTLSFailure(CancellationError()))
        #expect(!ConnectionCheck.isTLSFailure(NSError(domain: "other", code: -1202)))
        #expect(ConnectionCheck.isTLSFailure(URLError(.secureConnectionFailed)))
    }

    private func notEarmarkScripts() -> [FakeTransport] {
        let healthBad: [HTTPResponse] = [
            S.health(200, body: "<html></html>"), S.health(200, body: "[]"),
            S.health(200, body: "{\"status\":\"down\"}"), S.health(200, body: ""),
            S.health(404, body: ""), S.health(401, body: ""), S.health(403, body: ""), S.health(301, body: ""),
        ]
        var out = healthBad.map { transport($0) }
        out.append(transport(S.healthy(), .json(200, "[1]")))
        out.append(transport(S.healthy(), .json(403, "{}")))
        out.append(transport(S.healthy(), .json(404, "{}"), JobScript.job("done")))
        out.append(transport(S.healthy(), .json(404, "{}"), .json(403, "{}")))
        return out
    }

    @Test func notEarmark() async throws {
        let scripts = notEarmarkScripts()
        #expect(scripts.count == 12)
        for t in scripts { #expect(try await run(t) == .failed(.notEarmark)) }
    }

    @Test func tokenRejected() async throws {
        let t = transport(S.healthy(), .json(401, "{\"detail\":\"no\"}"))
        #expect(try await run(t) == .failed(.tokenRejected))
        #expect(t.requests.count == 2)
    }

    @Test func fallbackTokenRejected() async throws {
        let t = transport(S.healthy(), .json(404, "{}"), .json(401, "{}"))
        #expect(try await run(t) == .failed(.tokenRejected))
    }

    @Test func fallbackAccepts() async throws {
        let t = transport(S.healthy(), .json(404, "{}"), .json(404, "{}"))
        let result = try await run(t)
        #expect(S.lines(t) == ["GET /healthz", "GET /v1/whoami", "GET /v1/jobs/0123456789abcdef0123456789abcdef"])
        #expect(result == .accepted(ConnectionInfo(label: nil, apiVersion: nil, hasWhoami: false)))
    }

    @Test func randomProbeIDs() {
        let a = ConnectionCheck.randomProbeID().rawValue
        let b = ConnectionCheck.randomProbeID().rawValue
        #expect(a != b)
        for id in [a, b] {
            #expect(id.count == 32)
            #expect(id.allSatisfy { "0123456789abcdef".contains($0) })
        }
    }

    @Test func createsNothing() async throws {
        var scripts = notEarmarkScripts()
        scripts.append(transport(S.healthy(), CallScript.whoami("1.3")))
        scripts.append(transport(S.healthy(), .json(404, "{}"), .json(404, "{}")))
        scripts.append(transport(S.healthy(), .json(401, "{}")))
        scripts.append(transport(S.health(502, body: "")))
        scripts.append(transport(S.healthy(), .json(503, "{}")))
        let down = FakeTransport(); down.enqueue(failure: URLError(.timedOut)); scripts.append(down)
        for t in scripts {
            _ = try await run(t)
            #expect(!t.requests.isEmpty)
            S.assertOnlyGets(t)
        }
    }

    @Test func partialWhoamiAccepted() async throws {
        let cases: [(String, String?, EarmarkAPIVersion?)] = [
            ("{\"label\":\"operator\"}", "operator", nil),
            ("{\"label\":\"alex\",\"api_version\":\"1.3-beta\"}", "alex", nil),
            ("{}", nil, nil),
        ]
        for (body, label, version) in cases {
            let t = transport(S.healthy(), .json(200, body))
            #expect(try await run(t) == .accepted(ConnectionInfo(label: label, apiVersion: version, hasWhoami: true)))
        }
    }

    @Test func supportsCalls() {
        #expect(ConnectionInfo(label: nil, apiVersion: EarmarkAPIVersion(parsing: "1.2"), hasWhoami: true).supportsCalls)
        #expect(!ConnectionInfo(label: nil, apiVersion: EarmarkAPIVersion(parsing: "1.1"), hasWhoami: true).supportsCalls)
        #expect(!ConnectionInfo(label: nil, apiVersion: nil, hasWhoami: false).supportsCalls)
    }

    @Test func unavailable() async throws {
        #expect(try await run(transport(S.health(502, body: "bad gateway"))) == .failed(.unavailable(status: 502)))
        var retry = HTTPHeaders(); retry["Retry-After"] = "5"
        let t = transport(S.healthy(), .json(503, "{}", headers: retry))
        #expect(try await run(t) == .failed(.unavailable(status: 503)))
        let u = transport(S.healthy(), .json(404, "{}"), .json(500, "{}"))
        #expect(try await run(u) == .failed(.unavailable(status: 500)))
        let w = transport(S.healthy(), .json(502, "{}"))
        #expect(try await run(w) == .failed(.unavailable(status: 502)))
    }

    @Test func cancellationPropagates() async throws {
        let t = transport(S.healthy())
        let task = Task { () async throws -> ConnectionCheckResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await S.check(t).run(endpoint: TestEnv.endpoint, token: TestEnv.token)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(t.requests.isEmpty)

        let u = FakeTransport()
        u.enqueue(S.healthy())
        u.enqueue(failure: CancellationError())
        await #expect(throws: CancellationError.self) { try await run(u) }
    }

    @Test func messagesCarryNoServerText() async throws {
        let detail = "{\"detail\": \"SECRET-DETAIL \(TestEnv.tokenText)\"}"
        let scripts = [transport(S.healthy(), .json(401, detail)),
                       transport(S.healthy(), .json(503, detail)),
                       transport(S.health(502, body: detail))]
        for t in scripts {
            let result = try await run(t)
            guard case .failed(let failure) = result else { Issue.record("expected a failure"); continue }
            for text in ["\(result)", failure.message] {
                #expect(!text.contains("SECRET-DETAIL"))
                #expect(!text.contains(TestEnv.tokenText))
            }
        }
    }

    @Test func messagesDistinct() {
        let all: [ConnectionFailure] = [.cannotReach, .tlsFailure, .notEarmark, .unavailable(status: 502), .tokenRejected]
        let messages = all.map(\.message)
        #expect(Set(messages).count == 5)
        for m in messages { #expect(!m.isEmpty); #expect(!m.contains("\u{2014}")) }
        #expect(ConnectionFailure.unavailable(status: 502).message
                == "earmark is not answering right now (HTTP 502). Try again in a moment.")
    }
}
