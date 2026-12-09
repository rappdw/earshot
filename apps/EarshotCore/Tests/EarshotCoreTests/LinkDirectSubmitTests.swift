import Foundation
import Testing
import EarshotCore

struct LinkDirectSubmitTests {
    private func link(_ text: String = LinkHarness.youtube) throws -> LinkAddress {
        guard case .success(let address) = LinkAddress.check(text) else { throw CocoaError(.fileReadCorruptFile) }
        return address
    }

    struct Leaky: LocalizedError {
        var errorDescription: String? { "connection to \(TestEnv.tokenText) was lost" }
    }

    @Test func sendsOnlyThePost() async throws {
        let transport = FakeTransport()
        transport.enqueue(JobScript.accepted(TestEnv.jobID))
        let client = TestEnv.client(transport)
        let options = LinkOptions(initialPrompt: "Alex, earmark", language: "EN")
        let job = try await client.submitLinkDirectly(try link(), options: options, timeout: 7)
        #expect(job.jobID == TestEnv.jobID)
        #expect(transport.requests.count == 1, "no whoami first")
        var expected = try client.prepareLinkRequest(try link(), options: options).request
        #expect(expected.timeout == EarmarkClient.requestTimeout)
        expected.timeout = 7
        let sent = try #require(transport.requests.first)
        #expect(sent == expected, "headers and body as prepareLinkRequest builds them")
        #expect(sent.method == .post)
        #expect(sent.url.path == "/v1/links")
        #expect(sent.timeout == 7)
        #expect(sent.headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
    }

    @Test func acceptedStatusesAreTheJob() async throws {
        for status in [200, 201, 202] {
            let transport = FakeTransport()
            transport.enqueue(.json(status, JobScript.body(["job_id": TestEnv.jobID.rawValue, "status": "queued"])))
            let job = try await TestEnv.client(transport).submitLinkDirectly(try link(), timeout: 10)
            #expect(job.jobID == TestEnv.jobID)
        }
    }

    @Test func notFoundIsUnsupported() async throws {
        let transport = FakeTransport()
        transport.enqueue(JobScript.error(404, "Not Found"))
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitLinkDirectly(try link(), timeout: 10)
        }
        let unsupported = try #require(error as? LinksUnsupportedError)
        #expect(unsupported.serverVersion == nil)
        #expect(transport.requests.count == 1)
    }

    @Test func errorsAreRedacted() async throws {
        for status in [401, 413, 415, 422, 500, 503] {
            let transport = FakeTransport()
            transport.enqueue(JobScript.error(status, "refused for \(TestEnv.tokenText)"))
            let error = await TestEnv.thrown {
                try await TestEnv.client(transport).submitLinkDirectly(try link(), timeout: 10)
            }
            let failure = try #require(error as? EarmarkError, Comment(rawValue: "\(status)"))
            #expect(failure.status == status)
            #expect(!failure.detail.contains(TestEnv.tokenText))
            #expect(failure.detail.contains(EarmarkError.redactedMarker))
        }
        let transport = FakeTransport()
        transport.enqueue(failure: Leaky())
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitLinkDirectly(try link(), timeout: 10)
        }
        let failure = try #require(error as? EarmarkError)
        #expect(failure.reason == .noResponse)
        #expect(!failure.detail.contains(TestEnv.tokenText))
    }

    @Test func unknownLanguageFailsBeforeSending() async throws {
        let transport = FakeTransport()
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitLinkDirectly(
                try link(), options: LinkOptions(language: "xx"), timeout: 10)
        }
        #expect(error is EarmarkRequestError)
        #expect(transport.requests.isEmpty)
    }
}
