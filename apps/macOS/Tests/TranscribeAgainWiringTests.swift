import Foundation
import Testing
@testable import EarshotMac

/// Transcribe Again through the library model, over real files and the stub
/// transport: nothing leaves the process. The stub earmark is too old for
/// calls, so a started job ends at once without uploading anything.
@MainActor @Suite(.serialized) struct TranscribeAgainWiringTests {
    private static let tokenText = "test-token-not-real-0004"
    private static let offeredText =
        "This transcript was made before SoundMargin transcribed calls from the mix, so some words may appear twice."
    private static let requestedText =
        "Transcribing again from the mix. The earlier transcript is shown until the new one is ready."
    private static let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}, {"start": 4.0, "end": 6.0, "text": "hi", "speaker": "YOU", "words": []}], "diarization": []}"#
    private static let markdown = "# Transcript - Vendor call\n\n**[00:00:01] REMOTE-1:** hello there\n"

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-again-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("business", isDirectory: true), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func folder(_ name: String) -> URL {
            root.appendingPathComponent("business", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        }

        func bytes(_ name: String, _ file: String) -> Data? { try? Data(contentsOf: folder(name).appendingPathComponent(file)) }
        func exists(_ name: String, _ file: String) -> Bool {
            FileManager.default.fileExists(atPath: folder(name).appendingPathComponent(file).path)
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

    /// A call the CLI recorded (no profile): both channels, an older transcript, notes.
    /// `inPerson` makes it an in-person recording with the far channel only.
    @discardableResult
    private func meeting(_ folders: Folders, name: String, title: String, inPerson: Bool = false,
                         started: String = "2026-11-20T14:00:00Z") throws -> String {
        let url = folders.folder(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "\#(title)", "mode": "\#(inPerson ? "in-person" : "call")", "started_at": "\#(started)", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try wav(seconds: 90).write(to: url.appendingPathComponent("far_remote.wav"))
        if !inPerson { try wav(seconds: 90).write(to: url.appendingPathComponent("near_me.wav")) }
        try Data(Self.transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
        try Data(Self.markdown.utf8).write(to: url.appendingPathComponent("transcript.md"))
        try Data("## Summary\n- Budget agreed\n".utf8).write(to: url.appendingPathComponent("notes.md"))
        return "business/" + name
    }

    private func model(_ folders: Folders, host: String) -> MacLibraryModel {
        MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName)
    }

    /// An earmark that answers every request with an old contract version: no calls.
    private static func oldEarmark() -> StubURLProtocol.Handler {
        return { request in
            if request.url.path == "/v1/whoami" {
                return .answer(status: 200, headers: ["Content-Type": "application/json"],
                               body: Data(#"{"label":"alex","api_version":"1.1"}"#.utf8))
            }
            return .answer(status: 404)
        }
    }

    @Test func rowAndDetailOfferIt() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "offer.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.oldEarmark())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_vendor-call"
        let key = try meeting(folders, name: name, title: "Vendor call")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting(key)
        let before = try #require(library.rowFlagsForTesting(key: key))
        #expect(before.offered)
        #expect(!before.requested)
        #expect(before.canSummarize)
        #expect(before.canDeleteRecording)
        #expect(library.detailLinesForTesting().contains(Self.offeredText))

        let json = folders.bytes(name, "transcript.json")
        let md = folders.bytes(name, "transcript.md")
        let ok = await library.transcribeAgainAndWaitForTesting([key])
        #expect(ok)
        #expect(folders.bytes(name, "earlier-transcript.json") == json)
        #expect(folders.bytes(name, "earlier-transcript.md") == md)
        #expect(folders.exists(name, ".earshot-transcribe-again"))
        #expect(folders.bytes(name, "transcript.json") == json)
        let after = try #require(library.rowFlagsForTesting(key: key))
        #expect(!after.offered)
        #expect(after.requested)
        #expect(!after.canSummarize)
        #expect(!after.canDeleteRecording)
        #expect(library.detailLinesForTesting().contains(Self.requestedText))
        #expect(!library.detailLinesForTesting().contains(Self.offeredText))
        await library.waitForTranscriptionIdleForTesting()
    }

    @Test func requestThenFailureKeepsTheTranscript() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "failure.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.oldEarmark())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_vendor-call"
        let key = try meeting(folders, name: name, title: "Vendor call")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting(key)
        let json = folders.bytes(name, "transcript.json")
        let requested = await library.transcribeAgainAndWaitForTesting([key])
        #expect(requested)
        await library.waitForTranscriptionIdleForTesting()
        #expect(library.detailTranscriptForTesting?.contains("REMOTE-1: hello there") == true)
        #expect(folders.bytes(name, "transcript.json") == json)
        let row = try #require(library.rows.first { $0.id == key })
        #expect(row.isFailure)
        #expect(!row.statusText.isEmpty)
        let lines = library.detailLinesForTesting()
        #expect(lines.count == 2)
        #expect(lines.first == Self.requestedText)
        #expect(lines.last == row.statusText)
        #expect(StubURLProtocol.requests(host: host).filter { $0.method == "POST" }.isEmpty)
        #expect(folders.exists(name, ".earshot-transcribe-again"))
    }

    @Test func severalSelectedActOnQualifyingOnly() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "several.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.oldEarmark())
        defer { StubURLProtocol.unregister(host: host) }
        let a = try meeting(folders, name: "2026-11-20_140000_a", title: "A", started: "2026-11-20T14:00:00Z")
        let b = try meeting(folders, name: "2026-11-20_150000_b", title: "B", started: "2026-11-20T15:00:00Z")
        let standup = try meeting(folders, name: "2026-11-20_160000_c", title: "C", inPerson: true,
                                  started: "2026-11-20T16:00:00Z")
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let expected = library.rowIDsForTesting.filter { $0 == a || $0 == b }
        #expect(expected.count == 2)
        let keys = library.transcribeAgainKeysForTesting([standup, a, b])
        #expect(keys == expected)
        #expect(library.transcribeAgainTitleForTesting(keys) == "Transcribe 2 meetings again?")
        #expect(library.transcribeAgainTitleForTesting([a]) == "Transcribe \u{201C}A\u{201D} again?")
        #expect(library.transcribeAgainTitleForTesting([]) == nil)
        let requested = await library.transcribeAgainAndWaitForTesting(keys)
        #expect(requested)
        for name in ["2026-11-20_140000_a", "2026-11-20_150000_b"] {
            #expect(folders.exists(name, ".earshot-transcribe-again"))
        }
        #expect(!folders.exists("2026-11-20_160000_c", ".earshot-transcribe-again"))
        await library.waitForTranscriptionIdleForTesting()
    }

    @Test func inPersonMeetingIsNotOffered() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "inperson.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: Self.oldEarmark())
        defer { StubURLProtocol.unregister(host: host) }
        let key = try meeting(folders, name: "2026-11-20_160000_c", title: "C", inPerson: true)
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting(key)
        #expect(library.rowFlagsForTesting(key: key)?.offered == false)
        #expect(library.detailLinesForTesting().isEmpty)
        #expect(library.transcribeAgainKeysForTesting([key]).isEmpty)
    }
}
