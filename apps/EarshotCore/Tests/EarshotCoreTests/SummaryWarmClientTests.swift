import Foundation
import Testing
import EarshotCore

struct SummaryWarmClientTests {
    @Test func postsToWarmRouteWithNoBody() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(202, #"{"state":"loading"}"#))
        _ = try await TestEnv.client(transport).warmSummaryModel()
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == .post)
        #expect(request.url.path == "/v1/summaries/warm")
        #expect(request.body == .none)
        #expect(transport.sent.first?.body == nil)
    }

    @Test func postsUnderAPathPrefix() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(202, #"{"state":"loading"}"#))
        let endpoint = try #require(EarmarkEndpoint(string: "https://earmark.example.invalid/earmark"))
        _ = try await TestEnv.client(transport, endpoint: endpoint).warmSummaryModel()
        #expect(transport.requests.first?.url.path == "/earmark/v1/summaries/warm")
    }

    @Test func headersAreOnlyTokenAndAccept() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(202, #"{"state":"loading"}"#))
        _ = try await TestEnv.client(transport).warmSummaryModel()
        let headers = try #require(transport.requests.first?.headers)
        #expect(headers.fields.map(\.name) == ["Authorization", "Accept"])
        #expect(headers["Authorization"] == "Bearer " + TestEnv.tokenText)
    }

    @Test func stateDecodesContractExample() async throws {
        let transport = FakeTransport()
        transport.enqueue(HTTPResponse(status: 202, headers: HTTPHeaders(),
                                       body: try ContractExamples.data("summary-warm")))
        #expect(try await TestEnv.client(transport).warmSummaryModel() == .loading)
    }

    @Test(arguments: [
        (#"{"state":"always_loaded"}"#, SummaryWarmState.alwaysLoaded),
        (#"{"state":"warming-v2"}"#, .other),
        (#"{"state":7}"#, .other),
        (#"{}"#, .other),
        (#"[]"#, .other),
        ("not json", .other),
        ("", .other),
    ])
    func unknownStateIsOther(body: String, expected: SummaryWarmState) async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(202, body))
        #expect(try await TestEnv.client(transport).warmSummaryModel() == expected)
    }

    @Test(arguments: [
        (401, EarmarkError.Reason.unauthorized),
        (404, .notFound),
        (500, .other(status: 500)),
        (429, .other(status: 429)),
        (200, .other(status: 200)),
    ])
    func errorsMapToReasons(status: Int, reason: EarmarkError.Reason) async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(status, #"{"detail":"nope"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).warmSummaryModel() }
        #expect((error as? EarmarkError)?.reason == reason)
    }

    @Test func serviceUnavailableIsUnavailable() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(503, #"{"detail":"off"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).warmSummaryModel() }
        guard case .unavailable? = (error as? EarmarkError)?.reason else {
            Issue.record("expected unavailable, got \(String(describing: error))")
            return
        }
    }

    @Test func noAnswerIsNoResponseWithTheTokenRedacted() async throws {
        struct Leaky: Error, LocalizedError { var errorDescription: String? { "failed with " + TestEnv.tokenText } }
        let transport = FakeTransport()
        transport.enqueue(failure: Leaky())
        let error = await TestEnv.thrown { try await TestEnv.client(transport).warmSummaryModel() }
        let earmark = try #require(error as? EarmarkError)
        #expect(earmark.reason == .noResponse)
        #expect(!earmark.description.contains(TestEnv.tokenText))
    }

    @Test func errorTextCarriesNoToken() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(500, #"{"detail":"bad \#(TestEnv.tokenText)"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).warmSummaryModel() }
        #expect(!String(describing: error).contains(TestEnv.tokenText))
    }

    @Test func cancelledIsCancellation() async throws {
        let transport = GatedTransport()
        let task = Task {
            try await EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport)
                .warmSummaryModel()
        }
        await transport.waitForRequest()
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("expected cancellation")
        } catch {
            #expect(error is CancellationError)
        }
    }
}
