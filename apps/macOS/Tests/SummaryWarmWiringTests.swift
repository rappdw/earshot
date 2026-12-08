import Foundation
import Testing
@testable import EarshotMac

/// Opening a meeting in the library asks earmark to warm the summary model (step 24q),
/// through the real URLSession transport and the stub protocol: nothing leaves the process.
@MainActor @Suite(.serialized) struct SummaryWarmWiringTests {
    private static let tokenText = "test-token-not-real-0003"

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-warm-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            for context in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(context, isDirectory: true), withIntermediateDirectories: true)
            }
            try FileManager.default.createDirectory(
                at: support.appendingPathComponent("Transcription", isDirectory: true), withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }
    }

    /// whoami says 1.4 and the warm route accepts; anything else is a 404.
    private static func earmark() -> StubURLProtocol.Handler {
        return { request in
            let json = ["Content-Type": "application/json"]
            switch (request.method, request.url.path) {
            case ("GET", "/v1/whoami"):
                return .answer(status: 200, headers: json, body: Data(#"{"label":"operator","api_version":"1.4"}"#.utf8))
            case ("POST", "/v1/summaries/warm"):
                return .answer(status: 202, headers: json, body: Data(#"{"state":"loading"}"#.utf8))
            default:
                return .answer(status: 404)
            }
        }
    }

    /// A meeting with a transcript, and notes when `summarized`.
    private func meeting(_ folders: Folders, name: String, started: String, summarized: Bool) throws {
        let url = folders.root.appendingPathComponent("business", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "Weekly sync", "mode": "call", "started_at": "\#(started)", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}], "diarization": []}"#
        try Data(transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
        try Data("# Transcript\n\n**[00:00:01] REMOTE-1:** hello there\n".utf8)
            .write(to: url.appendingPathComponent("transcript.md"))
        if summarized { try Data("## Summary\n- Done\n".utf8).write(to: url.appendingPathComponent("notes.md")) }
    }

    private func model(_ folders: Folders, host: String) -> MacLibraryModel {
        MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName, warms: true)
    }

    @Test func openingUnsummarizedMeetingWarms() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "open.warm.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.earmark())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(folders, name: "2026-11-20_140000_sync", started: "2026-11-20T14:00:00Z", summarized: false)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(StubURLProtocol.requests(host: host).isEmpty)   // listing the meeting warms nothing
        await library.selectAndWaitForWarmForTesting("business/2026-11-20_140000_sync")

        let requests = StubURLProtocol.requests(host: host)
        #expect(requests.map { $0.method + " " + $0.url.path } == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        let warm = try #require(requests.last)
        #expect(warm.body.isEmpty)
        #expect(warm.header("Authorization") == "Bearer " + Self.tokenText)
    }

    @Test func openingSummarizedMeetingDoesNotWarm() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "summarized.warm.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.earmark())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(folders, name: "2026-11-20_140000_sync", started: "2026-11-20T14:00:00Z", summarized: true)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForWarmForTesting("business/2026-11-20_140000_sync")
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    @Test func multipleSelectionDoesNotWarm() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "many.warm.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.earmark())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(folders, name: "2026-11-20_140000_one", started: "2026-11-20T14:00:00Z", summarized: false)
        try meeting(folders, name: "2026-11-21_140000_two", started: "2026-11-21T14:00:00Z", summarized: false)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectManyAndWaitForWarmForTesting(
            ["business/2026-11-20_140000_one", "business/2026-11-21_140000_two"])
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }
}
