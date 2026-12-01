import Foundation
import Testing
import EarshotCore

struct MacTranscriberResumeTests {
    private let id = TestEnv.jobID

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var taken: [[String: Any]] = []
        func add(_ value: [String: Any]) { lock.withLock { taken.append(value) } }
        var all: [[String: Any]] { lock.withLock { taken } }
    }

    @Test func callStateIsInTheCallSlot() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let snapshots = Snapshot()
        let server = CallScript.Happy()
        let file = folder.fileURL(".earmark.json")
        h.transport.setHandler { request in
            if request.method == .get, request.url.path.hasPrefix("/v1/jobs/"),
               !request.url.path.hasSuffix("/transcript"),
               let data = try? Data(contentsOf: file),
               let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                snapshots.add(object)
            }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        let first = try #require(snapshots.all.first)
        let jobs = try #require(first["jobs"] as? [String: Any])
        #expect(Set(jobs.keys) == ["call"])
        let call = try #require(jobs["call"] as? [String: Any])
        #expect(call["job_id"] as? String == id.rawValue)
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func relaunchWhilePollingSendsNoSecondUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(failure: CancellationError())
        let first = h.transcriber()
        await h.settle(first)
        let saved = h.callState(folder)
        #expect(saved?.phase == .waiting)
        #expect(saved?.jobID == id)
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(id.rawValue)"])

        h.transport.enqueue(CallScript.job(id, "done"))
        h.transport.enqueue(try CallScript.transcript(id))
        h.transport.enqueue(JobScript.deleted(id))
        let second = h.transcriber()
        await h.settle(second)
        #expect(Array(h.calls.dropFirst(3)) == ["GET /v1/jobs/\(id.rawValue)",
                                                 "GET /v1/jobs/\(id.rawValue)/transcript",
                                                 "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.calls.filter { $0.hasPrefix("POST") }.count == 1)
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func relaunchWhileSubmittingUploadsOnce() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .submitting)
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.exists(folder, "transcript.json"))
    }

    @Test func inPersonResumesTheFarSlot() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let key = try h.farKey(folder)
        let cli: [String: Any] = ["jobs": ["far": ["job_id": id.rawValue, "key": key,
                                                   "submitted_at": "2026-11-28T10:00:00+01:00"]]]
        try JSONSerialization.data(withJSONObject: cli).write(to: folder.fileURL(".earmark.json"))
        h.transport.enqueue(JobScript.job(id, "done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["resumed"]))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)/transcript",
                            "DELETE /v1/jobs/\(id.rawValue)"])
        let found = try folder.readTranscript()
        let doc = try #require(found)
        #expect(doc.segments.map(\.text) == ["resumed"])
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func transcriptWithDeletingStateOnlyDeletes() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try Data("{}\n".utf8).write(to: folder.fileURL("transcript.json"))
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .deleting)
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.notices.isEmpty)
        #expect(try Data(contentsOf: folder.fileURL("transcript.json")) == Data("{}\n".utf8))
    }

    @Test func changedLanguageStartsOverWhileSubmitting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .submitting)
        h.settings = EarshotSettings(language: "fr")
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        #expect(try h.partText("language", ofRequestAt: post) == "fr")
    }

    @Test func deletingStateWithoutTranscriptDeletesThenStartsOver() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .deleting)
        h.transport.enqueue(JobScript.deleted(id))
        try h.scriptCallDone(id: JobScript.otherID)
        await h.settle(h.transcriber())
        // The first thing the row shows is the new upload, not the delete.
        #expect(h.statuses(of: folder).first == .uploading(percent: nil))
        #expect(h.calls.first == "DELETE /v1/jobs/\(id.rawValue)")
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.exists(folder, "transcript.json"))
    }
}
