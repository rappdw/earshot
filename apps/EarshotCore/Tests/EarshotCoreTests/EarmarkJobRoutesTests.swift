import Foundation
import Testing
import EarshotCore

struct EarmarkJobRoutesTests {
    private let id = TestEnv.jobID

    private func example(_ name: String, status: Int = 200) throws -> HTTPResponse {
        HTTPResponse(status: status, body: try ContractExamples.data(name))
    }

    @Test func everyRouteSendsBearerOnce() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try TestEnv.writeAudio(Data("a".utf8), named: "a.flac", in: dir)
        let transport = FakeTransport()
        transport.enqueue(try example("accepted", status: 202))
        transport.enqueue(try example("job-done"))
        transport.enqueue(try example("transcript-json"))
        transport.enqueue(try example("deleted"))
        let client = TestEnv.client(transport)
        _ = try await client.submitTranscription(audio: audio, stagingDirectory: dir.appendingPathComponent("s"))
        _ = try await client.job(id)
        _ = try await client.transcript(id)
        _ = try await client.deleteJob(id)
        #expect(transport.requests.count == 4)
        for request in transport.requests {
            let auth = request.headers.fields.filter { $0.name.lowercased() == "authorization" }
            #expect(auth.count == 1)
            #expect(auth.first?.value == "Bearer test-token-not-real-0001")
            #expect(request.headers["Accept"] == "application/json")
        }
        #expect(transport.requests.map(\.method) == [.post, .get, .get, .delete])
        #expect(transport.requests.dropFirst().allSatisfy { $0.timeout == EarmarkClient.requestTimeout })
        #expect(transport.requests.dropFirst().allSatisfy { $0.body == .none })
        #expect(transport.requests[1].headers.fields.map(\.name) == ["Authorization", "Accept"])
    }

    @Test func jobReturnsDecodedView() async throws {
        let transport = FakeTransport()
        transport.enqueue(try example("job-done"))
        let job = try await TestEnv.client(transport).job(id)
        #expect(job.status == .done)
        #expect(job.durationSeconds == 9.8)
        #expect(transport.requests[0].url.absoluteString == "https://earmark.example.invalid/v1/jobs/3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01")
    }

    @Test func transcriptRequestsJSONFormat() async throws {
        let transport = FakeTransport()
        transport.enqueue(try example("transcript-json"))
        let t = try await TestEnv.client(transport).transcript(id)
        #expect(t.segments.count == 2)
        let url = transport.requests[0].url
        #expect(url.path == "/v1/jobs/3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01/transcript")
        #expect(url.query == "format=json")
    }

    @Test func deleteReturnsPurgedJob() async throws {
        let transport = FakeTransport()
        transport.enqueue(try example("deleted"))
        let job = try await TestEnv.client(transport).deleteJob(id)
        #expect(job?.isPurged == true)
        #expect(transport.requests[0].method == .delete)
    }

    @Test func repeatedDeleteSucceeds() async throws {
        let transport = FakeTransport()
        transport.enqueue(try example("deleted"))
        transport.enqueue(try example("deleted"))
        let client = TestEnv.client(transport)
        let first = try await client.deleteJob(id)
        let second = try await client.deleteJob(id)
        #expect(first == second)
        #expect(first?.isPurged == true)
        #expect(transport.requests.count == 2)
    }

    @Test func deleteAccepts202And204WithEmptyBody() async throws {
        for status in [202, 204] {
            let transport = FakeTransport()
            transport.enqueue(status: status)
            #expect(try await TestEnv.client(transport).deleteJob(id) == nil)
        }
    }

    @Test func deleteOfRunningJobIsConflict() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(409, #"{"detail": "the job is still running"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).deleteJob(id) }
        #expect((error as? EarmarkError)?.reason == .conflict)
    }

    @Test func httpErrorsThrowEarmarkError() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try TestEnv.writeAudio(Data("a".utf8), named: "a.flac", in: dir)

        func run(_ response: HTTPResponse, _ call: (EarmarkClient) async throws -> Void) async -> EarmarkError? {
            let transport = FakeTransport()
            transport.enqueue(response)
            return await TestEnv.thrown { try await call(TestEnv.client(transport)) } as? EarmarkError
        }
        let e409 = await run(try example("error", status: 409)) { _ = try await $0.transcript(id) }
        #expect(e409?.reason == .conflict)
        #expect(e409?.detail == "this job has no transcript yet; it is queued")
        let e410 = await run(.json(410, #"{"detail": "the job was deleted"}"#)) { _ = try await $0.transcript(id) }
        #expect(e410?.reason == .gone)
        let e404 = await run(.json(404, #"{"detail": "job not found"}"#)) { _ = try await $0.job(id) }
        #expect(e404?.reason == .notFound)
        #expect(e404?.detail == "job not found")
        let e401 = await run(.json(401, #"{"detail": "missing or invalid token"}"#)) { _ = try await $0.deleteJob(id) }
        #expect(e401?.reason == .unauthorized)
        var headers = HTTPHeaders()
        headers["Retry-After"] = "5"
        let e503 = await run(.json(503, #"{"detail": "the job store is unavailable; try again shortly"}"#, headers: headers)) {
            _ = try await $0.submitTranscription(audio: audio, stagingDirectory: dir.appendingPathComponent("s"))
        }
        #expect(e503?.reason == .unavailable(retryAfter: 5))
        #expect(e503?.retryAfter == 5)
    }

    @Test func transportFailureIsNoResponse() async throws {
        let transport = FakeTransport()
        transport.enqueue(failure: URLError(.timedOut))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).job(id) }
        let e = try #require(error as? EarmarkError)
        #expect(e.reason == .noResponse)
        #expect(e.status == nil)
    }

    @Test func cancellationPassesThrough() async throws {
        let transport = FakeTransport()
        transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await TestEnv.client(transport).job(id) }
        #expect(error is CancellationError)
        #expect(!(error is EarmarkError))
    }

    @Test func failureAfterCancelIsCancellation() async throws {
        struct Plain: Error {}
        let transport = FakeTransport()
        transport.setHandler { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw Plain()
        }
        let client = TestEnv.client(transport)
        let id = self.id
        let task = Task { try await client.job(id) }
        let error = await TestEnv.thrown { try await task.value }
        #expect(error is CancellationError)
        #expect(transport.requests.count == 1)
    }

    @Test func cancelledBeforeSendSendsNothing() async throws {
        let transport = FakeTransport()
        let client = TestEnv.client(transport)
        let id = self.id
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.job(id)
        }
        let error = await TestEnv.thrown { try await task.value }
        #expect(error is CancellationError)
        #expect(transport.sent.isEmpty)
    }

    @Test func wrongTypeIsUnexpectedResponse() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(200, #"{"job_id": "a1", "status": 3}"#))
        transport.enqueue(.json(200, "<html>nope</html>"))
        let client = TestEnv.client(transport)
        let a = await TestEnv.thrown { try await client.job(id) } as? EarmarkError
        #expect(a?.reason == .unexpectedResponse)
        #expect(a?.status == 200)
        #expect(a?.detail == "earmark's answer to GET /v1/jobs/{id} could not be read")
        let b = await TestEnv.thrown { try await client.transcript(id) } as? EarmarkError
        #expect(b?.reason == .unexpectedResponse)
        #expect(b?.detail == "earmark's answer to GET /v1/jobs/{id}/transcript could not be read")
    }

    @Test func invalidJobIDIsUnexpectedResponse() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(200, #"{"job_id": "../x", "status": "done"}"#))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).job(id) } as? EarmarkError
        #expect(error?.reason == .unexpectedResponse)
    }
}
