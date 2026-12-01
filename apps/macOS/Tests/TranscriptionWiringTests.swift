import Foundation
import Testing
@testable import EarshotMac

/// The stub earmark the wiring tests talk to. Not main-actor isolated, so the
/// stub's handler can use it from any thread.
enum WiringEarmark {
    static let jobID = "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"
    static let jsonHeaders = ["Content-Type": "application/json"]

    /// Whether the stub refuses a submission.
    final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var refusing: Bool
        init(refusing: Bool = false) { self.refusing = refusing }
        var isRefusing: Bool {
            get { lock.withLock { refusing } }
            set { lock.withLock { refusing = newValue } }
        }
    }

    /// An earmark that accepts a job, finishes it at the first poll and serves
    /// a call transcript, or refuses the submission with 422.
    static func earmark(kind: String, refusal: Switch) -> StubURLProtocol.Handler {
        return { request in
            let path = request.url.path
            switch request.method {
            case "POST":
                if refusal.isRefusing {
                    return .answer(status: 422, headers: jsonHeaders, body: Data(#"{"detail":"the audio is too short"}"#.utf8))
                }
                return .answer(status: 202, headers: jsonHeaders,
                               body: Data(#"{"job_id":"\#(jobID)","status":"queued"}"#.utf8))
            case "DELETE":
                return .answer(status: 200, headers: jsonHeaders,
                               body: Data(#"{"job_id":"\#(jobID)","status":"done","purged_at":"2026-11-28T09:30:00Z"}"#.utf8))
            default:
                if path == "/v1/whoami" {
                    return .answer(status: 200, headers: jsonHeaders,
                                   body: Data(#"{"label":"alex","api_version":"1.3"}"#.utf8))
                }
                if path == "/v1/jobs/\(jobID)/transcript" {
                    return .answer(status: 200, headers: jsonHeaders, body: Data(transcriptJSON.utf8))
                }
                if path == "/v1/jobs/\(jobID)" {
                    return .answer(status: 200, headers: jsonHeaders,
                                   body: Data(#"{"job_id":"\#(jobID)","status":"done","kind":"\#(kind)"}"#.utf8))
                }
                return .answer(status: 404)
            }
        }
    }

    static let transcriptJSON = """
    {"job_id":"\(jobID)","language":"en","duration_s":2.0,
     "segments":[{"start":0.0,"end":1.0,"text":"hello","channel":"near"},
                 {"start":1.0,"end":2.0,"text":"world","channel":"far"}],
     "warnings":[],
     "channels":{"near":{"status":"transcribed","reason":null,"language":"en","duration_s":1.0,"peak_dbfs":-6.0},
                 "far":{"status":"transcribed","reason":null,"language":"en","duration_s":1.0,"peak_dbfs":-6.0}},
     "harmonize":{"enabled":true,"dropped":0}}
    """
}

/// The path from a stopped recording to a transcript, with real files and the
/// stub transport: nothing leaves the process. The tests await the model's
/// methods, each of which returns once its work is done.
@MainActor @Suite(.serialized) struct TranscriptionWiringTests {
    private static let tokenText = "test-token-not-real-0001"

    private struct Folders {
        let base: URL
        let staging: URL
        let support: URL
        let root: URL

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-transcription-\(UUID().uuidString)", isDirectory: true)
            staging = base.appendingPathComponent("Staging", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            for context in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(context, isDirectory: true), withIntermediateDirectories: true)
            }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }

        /// The one meeting folder under `<root>/<context>`.
        func delivered(in context: String) throws -> URL {
            let parent = root.appendingPathComponent(context, isDirectory: true)
            let found = names(parent)
            try #require(found.count == 1)
            return parent.appendingPathComponent(found[0], isDirectory: true)
        }
    }

    private func model(_ folders: Folders, host: String) -> MacTranscriptionModel {
        MacTranscriptionModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText, userName: "Alex",
            glossary: "", language: nil)
    }

    private func record(_ folders: Folders, mode: String, title: String) async throws {
        let recorder = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                   defaultContext: "business")
        await recorder.launch()
        recorder.setFormForTesting(mode: mode, title: title, context: "business")
        await recorder.startTapped()
        recorder.pushForTesting(seconds: 2)
        await recorder.stopTapped()
    }

    @Test func deliveredCallIsTranscribed() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "call.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: WiringEarmark.earmark(kind: "call", refusal: WiringEarmark.Switch()))
        defer { StubURLProtocol.unregister(host: host) }

        try await record(folders, mode: "call", title: "Weekly sync")
        let transcription = model(folders, host: host)
        await transcription.runPassAndWaitForTesting()

        let seen = StubURLProtocol.requests(host: host).map { "\($0.method) \($0.url.path)" }
        #expect(seen == ["GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(WiringEarmark.jobID)",
                         "GET /v1/jobs/\(WiringEarmark.jobID)/transcript", "DELETE /v1/jobs/\(WiringEarmark.jobID)"])
        let folder = try folders.delivered(in: "business")
        let names = folders.names(folder)
        #expect(names.contains("transcript.json"))
        #expect(names.contains("transcript.md"))
        #expect(!names.contains(".earmark.json"))
        #expect(transcription.rows.count == 1)
        #expect(transcription.rows.first?.title == "Weekly sync")
        #expect(transcription.rows.first?.statusText == "Done")
        #expect(transcription.menuRows == transcription.rows)
        let posted = transcription.postedNotificationIDs
        #expect(posted.count == 1)
        #expect(posted.first?.hasPrefix("earshot.transcript.") == true)
    }

    @Test func failureShowsReasonAndRetry() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "failure.earmark.example.invalid"
        let refusal = WiringEarmark.Switch(refusing: true)
        _ = StubURLProtocol.register(host: host, handler: WiringEarmark.earmark(kind: "transcription", refusal: refusal))
        defer { StubURLProtocol.unregister(host: host) }

        try await record(folders, mode: "in-person", title: "Standup")
        let transcription = model(folders, host: host)
        await transcription.runPassAndWaitForTesting()
        let failed = try #require(transcription.rows.first)
        #expect(failed.statusText.hasPrefix("Failed: earmark refused the recording (HTTP 422)"))
        #expect(failed.isFailure)
        #expect(failed.canRetry)
        #expect(transcription.postedNotificationIDs.isEmpty)

        refusal.isRefusing = false
        await transcription.retryAndWaitForTesting(id: failed.id)
        #expect(transcription.rows.first?.statusText == "Done")
        #expect(transcription.rows.first?.canRetry == false)
        let posts = StubURLProtocol.requests(host: host).filter { $0.method == "POST" }
        #expect(posts.count == 2)
        let folder = try folders.delivered(in: "business")
        #expect(folders.names(folder).contains("transcript.json"))
    }

    @Test func cliMeetingIsNotSent() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "cli.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: WiringEarmark.earmark(kind: "transcription", refusal: WiringEarmark.Switch()))
        defer { StubURLProtocol.unregister(host: host) }

        let folder = folders.root.appendingPathComponent("business/2026-11-28_100000_cli-call", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = #"{"title": "CLI call", "profile": "obsbot", "mode": "in-person"}"#
        try Data(record.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        try Data(repeating: 7, count: 4096).write(to: folder.appendingPathComponent("far_remote.flac"))
        let before = folders.names(folder)

        let transcription = model(folders, host: host)
        await transcription.runPassAndWaitForTesting()
        #expect(StubURLProtocol.requests(host: host).isEmpty)
        #expect(transcription.rows.isEmpty)
        #expect(folders.names(folder) == before)
    }
}
