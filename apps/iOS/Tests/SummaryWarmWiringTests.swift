import Foundation
import Testing
@testable import EarshotiOS

/// Opening a meeting asks earmark to warm the summary model (step 24q), through
/// the real URLSession transport and the stub protocol: nothing leaves the process.
@MainActor @Suite(.serialized) struct SummaryWarmWiringTests {
    private static let tokenText = "test-token-not-real-0003"
    private static let folderName = "2026-11-28_090000_weekly"

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-warm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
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

    private func meeting(in root: URL, summarized: Bool) throws {
        let folder = root.appendingPathComponent(Self.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"schema": 1, "segments": [{"speaker": "ROOM", "start": 1.0, "end": 2.0, "text": "one"}]}"#.utf8)
            .write(to: folder.appendingPathComponent("transcript.json"))
        try Data("# Transcript\n\n**[00:00:01] ROOM:** one\n".utf8)
            .write(to: folder.appendingPathComponent("transcript.md"))
        if summarized { try Data("## Summary\n- Done\n".utf8).write(to: folder.appendingPathComponent("notes.md")) }
    }

    @Test func openingUnsummarizedMeetingWarms() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = "open.warm.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.earmark())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: root, summarized: false)

        let library = LibraryModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                              token: Self.tokenText)
        await library.meetingOpenedAndWaitForTesting(folderName: Self.folderName)

        let requests = StubURLProtocol.requests(host: host)
        #expect(requests.map { $0.method + " " + $0.url.path } == ["GET /v1/whoami", "POST /v1/summaries/warm"])
        let warm = try #require(requests.last)
        #expect(warm.body.isEmpty)
        #expect(warm.header("Authorization") == "Bearer " + Self.tokenText)
    }

    @Test func openingSummarizedMeetingDoesNotWarm() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = "summarized.warm.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.earmark())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: root, summarized: true)

        let library = LibraryModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                              token: Self.tokenText)
        await library.meetingOpenedAndWaitForTesting(folderName: Self.folderName)
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }
}
