import Foundation
import Testing
import EarshotCore

struct CallSubmitTests {
    private let oldMessage = "earmark at this address speaks API version 1.1. Two-channel calls need version 1.2 or later. Update earmark, then try again."
    private let unknownMessage = "earmark at this address did not say which API version it speaks. Two-channel calls need version 1.2 or later. Update earmark, then try again."

    private func accept(_ h: CallHarness, version: String = "1.3") {
        h.transport.enqueue(CallScript.whoami(version))
        h.transport.enqueue(JobScript.accepted())
    }

    private func parts(_ h: CallHarness) throws -> (HTTPRequest, Data, [MultipartParser.Part]) {
        let sent = h.transport.sent[1]
        let body = try #require(sent.body)
        let parts = try MultipartParser.parse(body, contentType: sent.request.headers["Content-Type"] ?? "")
        return (sent.request, body, parts)
    }

    private func text(_ part: MultipartParser.Part) -> String { String(decoding: part.body, as: UTF8.self) }

    @Test func formHasNearAndFarOnly() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        accept(h)
        _ = try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging)
        let (request, body, parts) = try parts(h)
        #expect(request.method == .post)
        #expect(request.url.path == "/v1/calls")
        #expect(parts.map(\.name) == ["near", "far"])
        let nearBytes = try Data(contentsOf: h.near)
        let farBytes = try Data(contentsOf: h.far)
        #expect(parts[0].body == nearBytes)
        #expect(parts[1].body == farBytes)
        #expect(parts[0].filename == "near_me.flac")
        #expect(parts[1].filename == "far_remote.flac")
        #expect(parts.map { $0.headers["Content-Type"] } == ["audio/flac", "audio/flac"])
        #expect(request.headers["Content-Length"] == String(body.count))
        #expect(request.headers["Authorization"] == "Bearer test-token-not-real-0001")
    }

    @Test func formHasEveryOption() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        accept(h)
        let options = CallOptions(initialPrompt: "  Kubernetes, Alex ", language: "DE", harmonize: false)
        _ = try await h.client.submitCall(near: h.near, far: h.far, options: options, stagingDirectory: h.staging)
        let (_, _, parts) = try parts(h)
        #expect(parts.map(\.name) == ["initial_prompt", "language", "harmonize", "near", "far"])
        #expect(text(parts[0]) == "Kubernetes, Alex")
        #expect(text(parts[1]) == "de")
        #expect(text(parts[2]) == "false")
    }

    @Test(arguments: [nil, true, false] as [Bool?])
    func harmonizeField(_ value: Bool?) async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        accept(h)
        _ = try await h.client.submitCall(near: h.near, far: h.far, options: CallOptions(harmonize: value),
                                          stagingDirectory: h.staging)
        let (_, _, parts) = try parts(h)
        let harmonize = parts.first { $0.name == "harmonize" }
        switch value {
        case nil: #expect(harmonize == nil)
        case true?: #expect(harmonize.map(text) == "true")
        case false?: #expect(harmonize.map(text) == "false")
        }
    }

    @Test func stagingIsEmptyAfterSubmit() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        accept(h)
        _ = try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging)
        #expect(h.stagingFiles == [])
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.error(422, "unknown field 'x'"))
        let error = await TestEnv.thrown { try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging) }
        #expect((error as? EarmarkError)?.status == 422)
        #expect(h.stagingFiles == [])
    }

    @Test func acceptedAnswerDecodes() throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let response = HTTPResponse.json(202, try ContractExamples.text("call-accepted"))
        let job = try h.client.acceptedCallJob(from: response)
        #expect(job.jobID.rawValue == "5c8d2b7a1e3f4a6b9c0d2e4f6a8b1c3d")
        #expect(job.status == .queued)
    }

    @Test func oldServerRefusedBeforeUpload() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(CallScript.whoami("1.1"))
        let error = await TestEnv.thrown { try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging) }
        let refusal = try #require(error as? CallsUnsupportedError)
        #expect(refusal == CallsUnsupportedError(serverVersion: EarmarkAPIVersion(major: 1, minor: 1)))
        #expect(h.calls == ["GET /v1/whoami"])
        #expect(h.stagingFiles == [])
        #expect(refusal.description == oldMessage)
    }

    enum Unknown: CaseIterable, Sendable {
        case notFound, missing, null, number, garbage, html

        var response: HTTPResponse {
            switch self {
            case .notFound: return JobScript.error(404, "not found")
            case .missing: return CallScript.whoami(nil)
            case .null: return CallScript.whoamiRaw(#"{"label":"a","api_version":null}"#)
            case .number: return CallScript.whoamiRaw(#"{"label":"a","api_version":1.3}"#)
            case .garbage: return CallScript.whoami("abc")
            case .html: return HTTPResponse(status: 200, headers: ["Content-Type": "text/html"],
                                            body: Data("<html>hi</html>".utf8))
            }
        }
    }

    @Test(arguments: Unknown.allCases)
    func unknownVersionRefusedBeforeUpload(_ kind: Unknown) async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(kind.response)
        let error = await TestEnv.thrown { try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging) }
        let refusal = try #require(error as? CallsUnsupportedError)
        #expect(refusal.serverVersion == nil)
        #expect(h.calls == ["GET /v1/whoami"])
        #expect(refusal.description == unknownMessage)
    }

    @Test(arguments: ["1.2", "1.3", "1.10", "2.0"])
    func supportedServerUploads(_ version: String) async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        accept(h, version: version)
        let submission = try await h.client.submitCall(near: h.near, far: h.far, stagingDirectory: h.staging)
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/calls"])
        #expect(submission.serverVersion.description == version)
    }

    @Test func localRefusalSendsNothing() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let missing = h.dir.appendingPathComponent("nothing.flac")
        let empty = try TestEnv.writeAudio(Data(), named: "empty.flac", in: h.dir)

        var error = await TestEnv.thrown { try await h.client.submitCall(near: missing, far: h.far, stagingDirectory: h.staging) }
        #expect(error as? EarmarkRequestError == .fileMissing(field: "near"))
        error = await TestEnv.thrown { try await h.client.submitCall(near: h.near, far: empty, stagingDirectory: h.staging) }
        #expect(error as? EarmarkRequestError == .fileEmpty(field: "far"))
        error = await TestEnv.thrown {
            try await h.client.submitCall(near: h.near, far: h.far, options: CallOptions(language: "xx"),
                                          stagingDirectory: h.staging)
        }
        #expect(error as? EarmarkRequestError == .unknownLanguage("xx"))
        #expect(h.transport.requests.isEmpty)
    }
}
