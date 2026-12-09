import Foundation
import Testing
@testable import EarshotMac

/// A link item in the Mac library: its link instead of a player (step 24u).
@MainActor @Suite(.serialized) struct LinkMeetingWiringTests {
    private static let tokenText = "test-token-not-real-0005"
    private static let folderName = "2026-12-08_100000_the-roadmap-explained"
    private static let linkText = "https://youtu.be/k3Jx9Qp2LmA"

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-link-detail-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            for context in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(context, isDirectory: true), withIntermediateDirectories: true)
            }
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }
    }

    private func linkFolder(_ folders: Folders) throws {
        let url = folders.root.appendingPathComponent("business", isDirectory: true)
            .appendingPathComponent(Self.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"""
        {"title": "The roadmap, explained", "profile": "iphone", "mode": "link", "far_device": null,
         "near_device": null, "sample_rate": null, "far_channels": null, "near_channels": null,
         "started_at": "2026-12-08T10:00:00+0100", "ended_at": "2026-12-08T10:10:07+0100", "duration_sec": 9,
         "stop_reason": null, "files": {"far_remote": null, "near_me": null, "monitor_stereo": null},
         "context": "business", "source_url": "\#(Self.linkText)", "source": "youtube"}
        """#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try Data(#"{"schema": 1, "segments": [{"speaker": "SPEAKER", "start": 0.0, "end": 4.2, "text": "Here is the roadmap."}]}"#.utf8)
            .write(to: url.appendingPathComponent("transcript.json"))
        try Data("# Transcript - The roadmap, explained\n\n**[00:00:00] SPEAKER:** Here is the roadmap.\n\n".utf8)
            .write(to: url.appendingPathComponent("transcript.md"))
    }

    @Test func detailShowsTheSource() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "detail.links.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        try linkFolder(folders)

        let library = MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText, pasteboardName: folders.pasteboardName)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.rowTitlesForTesting == ["The roadmap, explained"])
        await library.selectAndWaitForTesting("business/" + Self.folderName)
        let detail = try #require(library.detail)
        #expect(detail.sourceText == Self.linkText)
        #expect(detail.playbackFiles.isEmpty)
        #expect(detail.hasTranscript)
        #expect(library.detailTranscriptForTesting?.contains("[00:00:00] Here is the roadmap.") == true)
        // one speaker only: the detail shows no speaker names (TranscriptPage's rule)
        #expect(library.detailTranscriptForTesting?.contains("SPEAKER") == false)
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }
}
