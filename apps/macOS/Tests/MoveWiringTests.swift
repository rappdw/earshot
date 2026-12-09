import Foundation
import Testing
@testable import EarshotMac

/// Move to another context through the library model, over real files and the
/// stub transport: nothing leaves the process.
@MainActor @Suite(.serialized) struct MoveWiringTests {
    private static let tokenText = "test-token-not-real-0003"
    private static let nameTaken = "A folder with the same name is already there. Neither folder was changed."
    private static let beingImported = "SoundMargin is importing a meeting. Try again when the import is finished."

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-move-\(UUID().uuidString)", isDirectory: true)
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

        func folder(_ context: String?, _ name: String) -> URL {
            (context.map { root.appendingPathComponent($0, isDirectory: true) } ?? root)
                .appendingPathComponent(name, isDirectory: true)
        }
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private func wav(seconds: Int) -> Data {
        let byteRate = 1000
        let dataBytes = byteRate * seconds
        var bytes = [UInt8]()
        bytes += Array("RIFF".utf8) + le32(UInt32(36 + dataBytes)) + Array("WAVE".utf8)
        bytes += Array("fmt ".utf8) + le32(16)
        bytes += [1, 0, 1, 0] + le32(UInt32(byteRate / 2)) + le32(UInt32(byteRate)) + [2, 0, 16, 0]
        bytes += Array("data".utf8) + le32(UInt32(dataBytes))
        var data = Data(bytes)
        data.append(Data(count: dataBytes))
        return data
    }

    /// A finished call the CLI recorded, with a transcript and notes. The transcript has two
    /// speakers, because a one-speaker page is shown without speaker labels.
    @discardableResult
    private func meeting(_ folders: Folders, context: String?, name: String, title: String) throws -> URL {
        let url = folders.folder(context, name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "\#(title)", "mode": "call", "started_at": "2026-11-20T14:00:00Z", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try wav(seconds: 90).write(to: url.appendingPathComponent("far_remote.wav"))
        let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}, {"start": 4.0, "end": 6.0, "text": "hi", "speaker": "YOU", "words": []}], "diarization": []}"#
        try Data(transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
        try Data("# Transcript\n\n**[00:00:01] REMOTE-1:** hello there\n".utf8)
            .write(to: url.appendingPathComponent("transcript.md"))
        try Data("## Summary\n- Budget agreed\n".utf8).write(to: url.appendingPathComponent("notes.md"))
        return url
    }

    private func model(_ folders: Folders, host: String) -> MacLibraryModel {
        MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func moveChoicesShowCurrentContextDisabled() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "choices.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        #expect(library.moveChoicesForTesting(["business/2026-11-20_140000_a"])
                == ["business:Business:disabled", "personal:Personal:enabled", "root:Other:enabled"])
        #expect(library.moveChoicesForTesting(["2026-11-20_140000_a"])
                == ["business:Business:enabled", "personal:Personal:enabled", "root:Other:disabled"])
        #expect(library.moveChoicesForTesting(["business/a", "personal/b"])
                == ["business:Business:enabled", "personal:Personal:enabled", "root:Other:enabled"])
    }

    @Test func selectManyClearsDetailAndCounts() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "many.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(folders, context: nil, name: "2026-11-20_140000_a", title: "A")
        try meeting(folders, context: nil, name: "2026-11-20_150000_b", title: "B")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting("2026-11-20_140000_a")
        #expect(library.detail != nil)
        #expect(library.selectionCountText == nil)
        library.selectManyForTesting(["2026-11-20_140000_a", "2026-11-20_150000_b"])
        #expect(library.selection == nil)
        #expect(library.detail == nil)
        #expect(library.selectionCountText == "2 meetings selected.")
        #expect(library.selectedKeysForTesting == ["2026-11-20_140000_a", "2026-11-20_150000_b"])
        library.selectManyForTesting(["2026-11-20_150000_b"])
        #expect(library.selection == "2026-11-20_150000_b")
        #expect(library.selectionCountText == nil)
        library.selectManyForTesting([])
        #expect(library.selection == nil)
        #expect(library.selectedKeysForTesting.isEmpty)
    }

    @Test func moveOneMeetingToBusiness() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "one.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_vendor-call"
        let old = try meeting(folders, context: nil, name: name, title: "Vendor call")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.sidebar.map(\.id) == ["all", "business", "personal", "other"])
        #expect(library.sidebar.map(\.count) == [1, 0, 0, 1])
        await library.selectAndWaitForTesting(name)

        let moved = await library.moveAndWaitForTesting([name], to: "business")
        #expect(moved)
        #expect(library.message == nil)
        #expect(!exists(old))
        #expect(exists(folders.folder("business", name)))
        #expect(library.selection == "business/" + name)
        #expect(library.detail?.key == "business/" + name)
        #expect(library.detailTranscriptForTesting?.contains("REMOTE-1: hello there") == true)
        #expect(library.detailNotesForTesting == "## Summary\n- Budget agreed\n")
        #expect(library.detailPlaybackFileNamesForTesting == ["far_remote.wav"])
        #expect(library.sidebar.map(\.id) == ["all", "business", "personal"])
        #expect(library.sidebar.map(\.count) == [1, 1, 0])
        library.selectSection("business")
        #expect(library.rowIDsForTesting == ["business/" + name])
        let record = try Data(contentsOf: folders.folder("business", name).appendingPathComponent("meeting.json"))
        #expect(String(decoding: record, as: UTF8.self).contains("\"context\": \"business\""))
    }

    @Test func moveSeveralToPersonalAndBack() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "several.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let a = "2026-11-20_140000_a"
        let b = "2026-11-20_150000_b"
        let c = "2026-11-20_160000_c"
        try meeting(folders, context: nil, name: a, title: "A")
        try meeting(folders, context: "business", name: b, title: "B")
        try meeting(folders, context: nil, name: c, title: "C")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        library.selectManyForTesting([a, "business/" + b, c])
        #expect(library.selectionCountText == "3 meetings selected.")

        let there = await library.moveAndWaitForTesting([a, "business/" + b, c], to: "personal")
        #expect(there)
        #expect(library.selectedKeysForTesting == ["personal/" + a, "personal/" + b, "personal/" + c])
        for name in [a, b, c] { #expect(exists(folders.folder("personal", name))) }
        #expect(library.sidebar.map(\.count) == [3, 0, 3])

        let back = await library.moveAndWaitForTesting(["personal/" + a, "personal/" + b, "personal/" + c], to: "root")
        #expect(back)
        #expect(library.selectedKeysForTesting == [a, b, c])
        for name in [a, b, c] {
            #expect(exists(folders.folder(nil, name)))
            let record = try Data(contentsOf: folders.folder(nil, name).appendingPathComponent("meeting.json"))
            #expect(!String(decoding: record, as: UTF8.self).contains("context"))
        }
    }

    @Test func refusedWhileImporting() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "importing.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_a"
        let url = try meeting(folders, context: nil, name: name, title: "A")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        library.setImportingForTesting(true)
        let moved = await library.moveAndWaitForTesting([name], to: "business")
        #expect(!moved)
        #expect(library.message == Self.beingImported)
        #expect(exists(url))
        #expect(!exists(folders.folder("business", name)))
        library.setImportingForTesting(false)
        library.message = nil
        let later = await library.moveAndWaitForTesting([name], to: "business")
        #expect(later)
        #expect(exists(folders.folder("business", name)))
    }

    @Test func collisionShowsMessage() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "collision.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_a"
        let url = try meeting(folders, context: nil, name: name, title: "A")
        let blocker = folders.folder("business", name)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocker.appendingPathComponent("x"))
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let moved = await library.moveAndWaitForTesting([name], to: "business")
        #expect(!moved)
        #expect(library.message == Self.nameTaken)
        #expect(exists(url.appendingPathComponent("meeting.json")))
        #expect(try Data(contentsOf: blocker.appendingPathComponent("x")) == Data("keep".utf8))
    }
}
