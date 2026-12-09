import Foundation
import Testing
import EarshotCore

struct LinkClientTests {
    /// The error `body` throws if it is a `T`, else nil.
    private func caught<T: Error>(_ type: T.Type, _ body: () throws -> Void) -> T? {
        do { try body() } catch let error as T { return error } catch { return nil }
        return nil
    }

    private func link(_ text: String) throws -> LinkAddress {
        guard case .success(let address) = LinkAddress.check(text) else { throw CocoaError(.fileReadCorruptFile) }
        return address
    }

    private func bodyObject(_ request: HTTPRequest) throws -> [String: Any] {
        guard case .bytes(let data) = request.body,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        return object
    }

    private func bodyText(_ request: HTTPRequest) -> String {
        if case .bytes(let data) = request.body { return String(decoding: data, as: UTF8.self) }
        return ""
    }

    // MARK: Request

    @Test func requestShape() throws {
        let client = TestEnv.client(FakeTransport())
        let prepared = try client.prepareLinkRequest(
            try link("https://youtu.be/k3Jx9Qp2LmA"),
            options: LinkOptions(initialPrompt: "Alex, earmark", language: "EN"))
        let request = prepared.request
        #expect(request.method == .post)
        #expect(request.url.absoluteString == "https://earmark.example.invalid/v1/links")
        #expect(request.headers.fields.map(\.name) == ["Authorization", "Accept", "Content-Type"])
        #expect(request.headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.timeout == EarmarkClient.requestTimeout)
        let object = try bodyObject(request)
        #expect(Set(object.keys) == ["url", "initial_prompt", "language"])
        #expect(object["url"] as? String == "https://youtu.be/k3Jx9Qp2LmA")
        #expect(object["initial_prompt"] as? String == "Alex, earmark")
        #expect(object["language"] as? String == "en")
        #expect(prepared.initialPrompt == "Alex, earmark")
        #expect(prepared.language == "en")
        #expect(!prepared.promptWasTrimmed)
    }

    @Test func urlIsSentVerbatim() throws {
        let client = TestEnv.client(FakeTransport())
        let texts = [
            "https://example.org/a?x=1&y=2", "https://example.org/a%2Fb", "https://example.org/a+b",
            "https://example.org/a#fragment", "https://example.org/ü/ñ", "HTTPS://EXAMPLE.ORG/Path",
            "https://example.org/a/b/c?next=https://other.example/x", "https://example.org/\u{1F600}",
        ]
        for text in texts {
            let address = try link(text)
            let request = try client.prepareLinkRequest(address).request
            #expect(try bodyObject(request)["url"] as? String == address.text, "decoded url of \(text)")
            #expect(!bodyText(request).contains("\\/"), "escaped slash in \(text)")
            #expect(bodyText(request).contains(address.text), "raw bytes of \(text)")
        }
    }

    @Test func emptyGlossaryAndDetectedLanguageAreLeftOut() throws {
        let client = TestEnv.client(FakeTransport())
        for options in [LinkOptions(), LinkOptions(initialPrompt: "", language: ""),
                        LinkOptions(initialPrompt: " \n ", language: "  ")] {
            let prepared = try client.prepareLinkRequest(try link("https://example.org/a"), options: options)
            #expect(Set(try bodyObject(prepared.request).keys) == ["url"])
            #expect(prepared.initialPrompt == nil && prepared.language == nil)
        }
    }

    @Test func longGlossaryIsTrimmedAsForAnUpload() throws {
        let client = TestEnv.client(FakeTransport())
        let glossary = (1...400).map { "word\($0)" }.joined(separator: ", ")
        let expected = InitialPrompt.trim(glossary)
        #expect(expected.wasTrimmed)
        let prepared = try client.prepareLinkRequest(try link("https://example.org/a"),
                                                     options: LinkOptions(initialPrompt: glossary))
        #expect(prepared.promptWasTrimmed)
        #expect(try bodyObject(prepared.request)["initial_prompt"] as? String == expected.text)
    }

    @Test func unknownLanguageSendsNothing() async throws {
        let transport = FakeTransport()
        let client = TestEnv.client(transport)
        #expect(throws: EarmarkRequestError.self) {
            try client.prepareLinkRequest(try link("https://example.org/a"), options: LinkOptions(language: "xx"))
        }
        let error = await TestEnv.thrown {
            try await client.submitLink(try link("https://example.org/a"), options: LinkOptions(language: "xx"))
        }
        #expect(error is EarmarkRequestError)
        #expect(transport.requests.isEmpty)
    }

    // MARK: Version

    @Test func requireLinksAcceptsOneFiveAndLater() async throws {
        for version in ["1.5", "1.5.1", "1.10", "2.0"] {
            let transport = FakeTransport()
            transport.enqueue(.json(200, #"{"label":"x","api_version":"\#(version)"}"#))
            let found = try await TestEnv.client(transport).requireLinks()
            #expect(found.description == EarmarkAPIVersion(parsing: version)?.description)
        }
    }

    @Test func requireLinksRefuses() async throws {
        let answers: [HTTPResponse] = [
            .json(200, #"{"api_version":"1.4"}"#), .json(200, #"{"label":"x"}"#),
            .json(200, #"{"api_version":"abc"}"#), .json(200, #"{"api_version":1.5}"#),
            .json(404, #"{"detail":"Not Found"}"#), .json(200, "[1,2]"), .json(200, "not json"),
        ]
        for answer in answers {
            let transport = FakeTransport()
            transport.enqueue(answer)
            let client = TestEnv.client(transport)
            let error = await TestEnv.thrown { try await client.submitLink(try link("https://example.org/a")) }
            #expect(error as? LinksUnsupportedError != nil, "answer \(answer.status)")
            #expect(transport.requests.map(\.url.path) == ["/v1/whoami"], "no POST after \(answer.status)")
        }
        #expect(LinksUnsupportedError(serverVersion: nil).description == LinksUnsupportedError.message)
        let transport = FakeTransport()
        transport.enqueue(.json(200, #"{"api_version":"1.4"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).requireLinks() }
        #expect((error as? LinksUnsupportedError)?.serverVersion == EarmarkAPIVersion(major: 1, minor: 4))
    }

    @Test func requireLinksPassesOtherErrorsThrough() async throws {
        for status in [401, 503, 500] {
            let transport = FakeTransport()
            transport.enqueue(JobScript.error(status, "no"))
            let error = await TestEnv.thrown { try await TestEnv.client(transport).requireLinks() }
            #expect((error as? EarmarkError)?.status == status)
        }
        let transport = FakeTransport()
        transport.enqueue(failure: URLError(.notConnectedToInternet))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).requireLinks() }
        #expect((error as? EarmarkError)?.reason == .noResponse)
    }

    // MARK: Answer

    @Test func submitSendsWhoamiThenThePost() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(200, #"{"api_version":"1.5"}"#))
        transport.enqueue(JobScript.accepted(LinkServer.jobID))
        let accepted = try await TestEnv.client(transport).submitLink(try link("https://example.org/a"))
        #expect(accepted.jobID == LinkServer.jobID)
        #expect(transport.requests.map { "\($0.method.rawValue) \($0.url.path)" }
                == ["GET /v1/whoami", "POST /v1/links"])
    }

    @Test func postNotFoundIsUnsupported() throws {
        let client = TestEnv.client(FakeTransport())
        let error = caught(LinksUnsupportedError.self) {
            _ = try client.acceptedLinkJob(from: .json(404, #"{"detail":"Not Found"}"#))
        }
        #expect(error != nil)
        #expect(error?.serverVersion == nil)
    }

    @Test func otherStatusesAreEarmarkErrors() throws {
        let client = TestEnv.client(FakeTransport())
        for status in [401, 413, 415, 422, 503, 500] {
            let error = caught(EarmarkError.self) {
                _ = try client.acceptedLinkJob(from: JobScript.error(status, "text \(status)"))
            }
            #expect(error?.status == status)
            #expect(error?.detail == "text \(status)")
        }
        let unreadable = caught(EarmarkError.self) {
            _ = try client.acceptedLinkJob(from: .json(202, "nope"))
        }
        #expect(unreadable?.reason == .unexpectedResponse)
        #expect(unreadable?.detail.contains("POST /v1/links") == true)
        #expect(try client.acceptedLinkJob(from: JobScript.accepted(LinkServer.jobID)).jobID == LinkServer.jobID)
    }

    @Test func tokenIsRedactedFromErrors() throws {
        let client = TestEnv.client(FakeTransport())
        let error = caught(EarmarkError.self) {
            _ = try client.acceptedLinkJob(from: JobScript.error(422, "bad \(TestEnv.tokenText) token"))
        }
        #expect(error != nil)
        #expect(error?.detail.contains(TestEnv.tokenText) == false)
        #expect(error?.detail.contains(EarmarkError.redactedMarker) == true)
    }
}
