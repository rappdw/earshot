import Foundation
import Testing
import EarshotCore

struct EarmarkEndpointTests {
    @Test func acceptsHTTPS() {
        let e = EarmarkEndpoint(string: "  https://earmark.example.invalid \n")
        #expect(e?.baseURL.absoluteString == "https://earmark.example.invalid")
        #expect(EarmarkEndpoint(string: "HTTPS://earmark.example.invalid") != nil)
        #expect(EarmarkEndpoint(url: URL(string: "https://earmark.example.invalid/x")!) != nil)
    }

    @Test func refusesHTTP() {
        #expect(EarmarkEndpoint(string: "http://earmark.example.invalid") == nil)
        #expect(EarmarkEndpoint(string: "earmark.example.invalid") == nil)
        #expect(EarmarkEndpoint(string: "ftp://earmark.example.invalid") == nil)
        #expect(EarmarkEndpoint(url: URL(string: "http://earmark.example.invalid")!) == nil)
    }

    @Test func refusesEmptyHost() {
        #expect(EarmarkEndpoint(string: "https://") == nil)
        #expect(EarmarkEndpoint(string: "https:///path") == nil)
        #expect(EarmarkEndpoint(string: "") == nil)
    }

    @Test func refusesUserPasswordQueryFragment() {
        for bad in ["https://Alex@earmark.example.invalid", "https://Alex:pw@earmark.example.invalid",
                    "https://earmark.example.invalid?a=b", "https://earmark.example.invalid/?",
                    "https://earmark.example.invalid#frag", "https://earmark.example.invalid/#"] {
            #expect(EarmarkEndpoint(string: bad) == nil, "\(bad)")
        }
    }

    @Test func keepsPortAndPrefix() {
        let e = EarmarkEndpoint(string: "https://earmark.example.invalid:8443/pre/fix")
        #expect(e?.baseURL.absoluteString == "https://earmark.example.invalid:8443/pre/fix")
        #expect(e?.description == "https://earmark.example.invalid:8443/pre/fix")
    }

    @Test func stripsTrailingSlashes() {
        #expect(EarmarkEndpoint(string: "https://earmark.example.invalid/")?.baseURL.absoluteString
                == "https://earmark.example.invalid")
        #expect(EarmarkEndpoint(string: "https://earmark.example.invalid/pre//")?.baseURL.absoluteString
                == "https://earmark.example.invalid/pre")
    }

    @Test func routesUnderPrefix() async throws {
        let cases: [(String, String)] = [
            ("https://earmark.example.invalid/earmark/", "https://earmark.example.invalid/earmark"),
            ("https://earmark.example.invalid", "https://earmark.example.invalid"),
            ("https://earmark.example.invalid/", "https://earmark.example.invalid"),
            ("https://earmark.example.invalid:8443/pre/", "https://earmark.example.invalid:8443/pre"),
        ]
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try TestEnv.writeAudio(Data("a".utf8), named: "a.flac", in: dir)
        for (input, base) in cases {
            let transport = FakeTransport()
            transport.enqueue(.json(202, #"{"job_id": "abc"}"#))
            transport.enqueue(.json(200, #"{"job_id": "abc", "status": "queued"}"#))
            transport.enqueue(.json(200, #"{"segments": []}"#))
            transport.enqueue(.json(200, #"{"job_id": "abc", "status": "done"}"#))
            let client = TestEnv.client(transport, endpoint: EarmarkEndpoint(string: input)!)
            let id = JobID("abc")!
            _ = try await client.submitTranscription(audio: audio, stagingDirectory: dir.appendingPathComponent("s"))
            _ = try await client.job(id)
            _ = try await client.transcript(id)
            _ = try await client.deleteJob(id)
            #expect(transport.requests.map(\.url.absoluteString) == [
                base + "/v1/transcriptions", base + "/v1/jobs/abc",
                base + "/v1/jobs/abc/transcript?format=json", base + "/v1/jobs/abc",
            ])
        }
    }

    @Test func tokenRefusesEmptySpacesAndControl() {
        for bad in ["", "   ", "a b", "a\nb", "a\r\nX: y", "tok\u{e9}n", "a\u{7F}b", "a\tb"] {
            #expect(EarmarkToken(bad) == nil, "\(bad.debugDescription)")
        }
    }

    @Test func tokenTrimsSurroundingWhitespace() {
        let t = EarmarkToken("  test-token-not-real-0001\n")
        #expect(t != nil)
        #expect(t?.withSecret { $0 } == "test-token-not-real-0001")
    }
}
