import Foundation
import Testing
import EarshotCore

struct WhoamiTests {
    @Test func contractExamplesDecode() throws {
        let plain = try JSONDecoder().decode(EarmarkIdentity.self, from: ContractExamples.data("whoami"))
        #expect(plain.label == "operator")
        #expect(plain.apiVersion == EarmarkAPIVersion(major: 1, minor: 3))
        let person = try JSONDecoder().decode(EarmarkIdentity.self, from: ContractExamples.data("whoami-person"))
        #expect(person.label == "alex")
    }

    @Test func clientReadsWhoami() async throws {
        let transport = FakeTransport()
        transport.enqueue(CallScript.whoami("1.3"))
        let identity = try await TestEnv.client(transport).whoami()
        #expect(identity.apiVersionText == "1.3")
        #expect(transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } == ["GET /v1/whoami"])
    }

    @Test func wrongTypesGiveNil() throws {
        let data = Data(#"{"label": 5, "api_version": 1.3}"#.utf8)
        let identity = try JSONDecoder().decode(EarmarkIdentity.self, from: data)
        #expect(identity.label == nil)
        #expect(identity.apiVersionText == nil)
    }

    @Test(arguments: [("1.2", 1, 2, 0), ("1.3", 1, 3, 0), ("1.10", 1, 10, 0), ("2.0", 2, 0, 0),
                      ("1.3.4", 1, 3, 4), ("1.02", 1, 2, 0), ("123456.1.999999", 123456, 1, 999999)])
    func versionParsing(_ text: String, _ major: Int, _ minor: Int, _ patch: Int) {
        #expect(EarmarkAPIVersion(parsing: text) == EarmarkAPIVersion(major: major, minor: minor, patch: patch))
    }

    @Test(arguments: ["abc", "1", " 1.3", "1.3 ", "v1.3", "1.3.0.1", "", "1.", ".3", "1..3", "+1.3", "-1.3",
                      "1.3-beta", "１.３", "1234567.1", "1.٣"])
    func invalidVersionText(_ text: String) {
        #expect(EarmarkAPIVersion(parsing: text) == nil)
    }

    @Test func versionOrdering() throws {
        let v = { (t: String) in EarmarkAPIVersion(parsing: t)! }
        #expect(v("1.2") < v("1.3"))
        #expect(v("1.3") < v("1.10"))
        #expect(v("1.10") < v("2.0"))
        #expect(v("1.2.0") == v("1.2"))
        #expect(v("1.2.1") > v("1.2"))
        #expect(!v("1.1").supportsCalls)
        #expect(v("1.2").supportsCalls)
        #expect(v("1.2.0").description == "1.2")
        #expect(v("1.2.1").description == "1.2.1")
    }

    @Test func requireCallsReturnsVersion() async throws {
        let transport = FakeTransport()
        transport.enqueue(CallScript.whoami("1.3"))
        let version = try await TestEnv.client(transport).requireCalls()
        #expect(version == EarmarkAPIVersion(major: 1, minor: 3))
    }

    @Test func otherErrorsPassThrough() async throws {
        let cases: [(HTTPResponse?, EarmarkError.Reason)] = [
            (JobScript.error(401, "bad token"), .unauthorized),
            (JobScript.error(503, "busy"), .unavailable(retryAfter: nil)),
            (nil, .noResponse),
        ]
        for (response, reason) in cases {
            let transport = FakeTransport()
            if let response { transport.enqueue(response) } else { transport.enqueue(failure: URLError(.notConnectedToInternet)) }
            let error = await TestEnv.thrown { try await TestEnv.client(transport).requireCalls() }
            #expect((error as? EarmarkError)?.reason == reason)
        }
    }

    @Test func cancellationPassesThrough() async throws {
        let transport = FakeTransport()
        transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await TestEnv.client(transport).requireCalls() }
        #expect(error is CancellationError)
    }

    @Test func messageHasNoServerText() async throws {
        let transport = FakeTransport()
        transport.enqueue(CallScript.whoami("1.1; drop"))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).requireCalls() }
        let refusal = try #require(error as? CallsUnsupportedError)
        #expect(refusal.serverVersion == nil)
        #expect(!refusal.description.contains(";"))
        #expect(!refusal.description.contains("drop"))
        #expect(!refusal.description.contains(TestEnv.tokenText))
    }
}
