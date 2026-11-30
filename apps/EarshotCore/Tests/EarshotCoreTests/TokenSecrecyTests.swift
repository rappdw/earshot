import Foundation
import Testing
import EarshotCore

struct TokenSecrecyTests {
    private let token = TestEnv.tokenText
    private let id = TestEnv.jobID

    private func assertHidden(_ error: EarmarkError, _ name: String) {
        var dumped = ""
        dump(error, to: &dumped)
        let texts = [error.detail, error.description, String(reflecting: error),
                     error.localizedDescription, dumped, "\(error)"]
        for text in texts { #expect(!text.contains(token), "\(name): token in \(text)") }
        // Not even a prefix of at least 8 characters survives.
        for text in texts { #expect(!text.contains(String(token.prefix(8))), "\(name): token prefix") }
    }

    @Test func errorDetailEchoingTokenIsRedacted() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(401, #"{"detail": "bad token \#(token)"}"#))
        let e = try #require(await TestEnv.thrown { try await TestEnv.client(transport).job(id) } as? EarmarkError)
        #expect(e.reason == .unauthorized)
        #expect(e.detail == "bad token [redacted]")
        assertHidden(e, "detail")
    }

    @Test func rawBodyEchoingTokenIsRedacted() async throws {
        let transport = FakeTransport()
        // The token starts before character 200 and would be cut half-way without redaction first.
        let html = "<html>" + String(repeating: "x", count: 190 - 6) + token + "</html>"
        transport.enqueue(HTTPResponse(status: 502, body: Data(html.utf8)))
        let e = try #require(await TestEnv.thrown { try await TestEnv.client(transport).job(id) } as? EarmarkError)
        #expect(e.reason == .other(status: 502))
        #expect(e.detail.contains("[redacted]"))
        assertHidden(e, "raw")
        // Every token fragment of 3+ characters cut at the end is also gone.
        #expect(!e.detail.hasSuffix(String(token.prefix(3))))
    }

    @Test func noResponseErrorEchoingTokenIsRedacted() async throws {
        struct Leaky: LocalizedError { let text: String; var errorDescription: String? { text } }
        let transport = FakeTransport()
        transport.enqueue(failure: Leaky(text: "TLS failed for Bearer \(token) at host"))
        let e = try #require(await TestEnv.thrown { try await TestEnv.client(transport).job(id) } as? EarmarkError)
        #expect(e.reason == .noResponse)
        #expect(e.detail == "TLS failed for Bearer [redacted] at host")
        assertHidden(e, "noResponse")
    }

    @Test func unexpectedResponseHasNoBodyText() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(200, "<html>\(token)</html>"))
        let e = try #require(await TestEnv.thrown { try await TestEnv.client(transport).job(id) } as? EarmarkError)
        #expect(e.reason == .unexpectedResponse)
        #expect(!e.detail.contains("html"))
        assertHidden(e, "unexpected")
    }

    @Test func clientDescriptionHidesToken() {
        let client = TestEnv.client(FakeTransport())
        var dumped = ""
        dump(client, to: &dumped)
        for text in ["\(client)", String(reflecting: client), dumped] {
            #expect(!text.contains(token))
            #expect(!text.contains(String(token.prefix(8))))
        }
    }

    @Test func tokenDescriptionIsRedacted() {
        let t = TestEnv.token
        var dumped = ""
        dump(t, to: &dumped)
        #expect("\(t)" == "EarmarkToken(redacted)")
        #expect(String(reflecting: t) == "EarmarkToken(redacted)")
        #expect(!dumped.contains(token))
        #expect(!dumped.contains("value"))
    }

    @Test func headersDescriptionAndDumpHideAuthorization() {
        var headers = HTTPHeaders()
        headers["Authorization"] = "Bearer \(token)"
        headers["proxy-authorization"] = "Basic cHJveHk6c2VjcmV0"
        headers["Accept"] = "application/json"
        let request = HTTPRequest(method: .get, url: URL(string: "https://earmark.example.invalid/v1/jobs/a")!,
                                  headers: headers)
        let response = HTTPResponse(status: 200, headers: headers)
        var dumpedRequest = ""
        dump(request, to: &dumpedRequest)
        var dumpedResponse = ""
        dump(response, to: &dumpedResponse)
        for text in ["\(request)", String(reflecting: request), dumpedRequest, "\(headers)",
                     String(reflecting: headers), dumpedResponse, "\(response)"] {
            #expect(!text.contains(token))
            #expect(!text.contains("cHJveHk6"))
        }
        #expect("\(headers)" == "[Authorization: [redacted], proxy-authorization: [redacted], Accept: application/json]")
        #expect(dumpedRequest.contains("application/json"))
        #expect(dumpedRequest.contains("[redacted]"))
        // Lookup and equality are unchanged.
        #expect(headers["authorization"] == "Bearer \(token)")
    }

    @Test func preparedUploadDescriptionHidesToken() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try TestEnv.writeAudio(Data("a".utf8), named: "a.flac", in: dir)
        let p = try await TestEnv.client(FakeTransport()).prepareTranscriptionUpload(
            audio: audio, stagingDirectory: dir.appendingPathComponent("s"))
        var dumped = ""
        dump(p, to: &dumped)
        #expect(!dumped.contains(token))
        #expect(!"\(p)".contains(token))
    }
}
