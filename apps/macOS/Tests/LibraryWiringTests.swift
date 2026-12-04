import AppKit
import Foundation
import Testing
@testable import EarshotMac

/// What the stub earmark answers to a summary: accept, finish at the first poll, serve the text.
enum LibraryEarmark {
    static let jobID = "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"
    static let jsonHeaders = ["Content-Type": "application/json"]

    static func summaries() -> StubURLProtocol.Handler {
        return { request in
            let path = request.url.path
            switch request.method {
            case "POST":
                return .answer(status: 202, headers: jsonHeaders,
                               body: Data(#"{"job_id":"\#(jobID)","status":"queued"}"#.utf8))
            case "DELETE":
                return .answer(status: 200, headers: jsonHeaders,
                               body: Data(#"{"job_id":"\#(jobID)","status":"done","purged_at":"2026-11-28T09:30:00Z"}"#.utf8))
            default:
                if path == "/v1/jobs/\(jobID)/summary" {
                    return .answer(status: 200, headers: jsonHeaders,
                                   body: Data(###"{"job_id":"\###(jobID)","text":"## Summary\nWe agreed.","model":"m1"}"###.utf8))
                }
                if path == "/v1/jobs/\(jobID)" {
                    return .answer(status: 200, headers: jsonHeaders,
                                   body: Data(#"{"job_id":"\#(jobID)","status":"done","kind":"summary"}"#.utf8))
                }
                return .answer(status: 404)
            }
        }
    }
}

/// The library over real files and the stub transport: nothing leaves the process.
@MainActor @Suite(.serialized) struct LibraryWiringTests {
    private static let tokenText = "test-token-not-real-0002"
    private static let folderName = "2026-11-20_140000_vendor-call"
    private static let notesText = "## Summary\n- Budget agreed\n"

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-library-\(UUID().uuidString)", isDirectory: true)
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

    /// A WAV header whose byte rate and data size give `seconds` of audio.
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

    /// A call the CLI recorded: `.wav` audio, an old transcript with `REMOTE-1`, notes.
    @discardableResult
    private func cliMeeting(_ folders: Folders, context: String? = "business", name: String = folderName,
                            transcribed: Bool = true, startedAt: String? = "2026-11-20T14:00:00Z",
                            title: String = "Vendor call") throws -> URL {
        let url = folders.folder(context, name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let started = startedAt.map { "\"\($0)\"" } ?? "null"
        let record = #"{"title": "\#(title)", "mode": "call", "started_at": \#(started), "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try wav(seconds: 90).write(to: url.appendingPathComponent("far_remote.wav"))
        if transcribed {
            let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}, {"start": 4.0, "end": 6.0, "text": "hi", "speaker": "YOU", "words": []}], "diarization": []}"#
            try Data(transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
            try Data("# Transcript - Vendor call\n\n**[00:00:01] REMOTE-1:** hello there\n".utf8)
                .write(to: url.appendingPathComponent("transcript.md"))
        }
        try Data(Self.notesText.utf8).write(to: url.appendingPathComponent("notes.md"))
        return url
    }

    private func model(_ folders: Folders, host: String) -> MacLibraryModel {
        MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName)
    }

    @Test func cliMeetingAppearsWithTranscriptAndNotes() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "list.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        try cliMeeting(folders)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.rowTitlesForTesting == ["Vendor call"])
        #expect(library.sidebar.map(\.id) == ["all", "business", "personal"])
        #expect(library.sidebar.map(\.count) == [1, 1, 0])
        await library.selectAndWaitForTesting("business/" + Self.folderName)
        let transcript = try #require(library.detailTranscriptForTesting)
        #expect(transcript.contains("REMOTE-1: hello there"))
        #expect(transcript.contains("YOU: hi"))
        #expect(library.detailNotesForTesting == Self.notesText)
        #expect(library.detail?.durationText == "1:30")
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    @Test func selectingMeetingsKeepsTheListAndStartsNoRescan() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "select.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let same = "2026-11-05T09:00:00Z"
        try cliMeeting(folders, context: "business", name: "2026-11-05_090000_b", startedAt: same, title: "Business one")
        try cliMeeting(folders, context: "personal", name: "2026-11-05_090000_p", startedAt: same, title: "Personal one")
        try cliMeeting(folders, context: nil, name: "2026-11-04_090000_r", startedAt: "2026-11-04T09:00:00Z", title: "Root one")
        try cliMeeting(folders, context: "business", name: "2026-11-03_090000_n", startedAt: nil, title: "No start")

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let order = library.rowIDsForTesting
        #expect(order.count == 4)
        for id in order.reversed() {
            library.select(id)
            #expect(library.openRefreshTask == nil)
            await library.openDetailTask?.value
            #expect(library.rowIDsForTesting == order)
            #expect(library.selection == id)
            #expect(library.detail?.key == id)
            #expect(library.detail?.title == library.rows.first { $0.id == id }?.title)
        }
        let last = try #require(order.first)
        await library.refreshAndWaitForTesting()
        #expect(library.rowIDsForTesting == order)
        #expect(library.selection == last)
        #expect(library.detail?.key == last)
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    @Test func copyPointerPutsTheLineOnThePasteboard() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "pointer.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        library.copyRecordingPointer(key: "business/" + Self.folderName)
        #expect(library.pasteboardStringForTesting == "**Recording**: " + url.standardizedFileURL.path + "/")
    }

    @Test func renameChangesTheListTitle() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "rename.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let saved = await library.rename(key: "business/" + Self.folderName, to: "  Renamed call ")
        #expect(saved)
        await library.refreshAndWaitForTesting()
        #expect(library.rowTitlesForTesting == ["Renamed call"])
        let record = try Data(contentsOf: url.appendingPathComponent("meeting.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: record) as? [String: Any])
        #expect(object["title"] as? String == "Renamed call")
        #expect(FileManager.default.fileExists(atPath: url.path))
        let refused = await library.rename(key: "business/" + Self.folderName, to: "   ")
        #expect(!refused)
        #expect(library.message == "Enter a title.")
    }

    @Test func deleteRemovesTheFolder() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "delete.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting("business/" + Self.folderName)
        let deleted = await library.delete(key: "business/" + Self.folderName)
        #expect(deleted)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await library.refreshAndWaitForTesting()
        #expect(library.rowTitlesForTesting.isEmpty)
        #expect(library.selection == nil)
        #expect(library.message == nil)
    }

    @Test func deleteIsRefusedWhileTheCLIIsStillRecording() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "recording.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        // Audio written just now and no end in meeting.json: the CLI is still recording.
        let url = folders.folder(nil, "2026-11-28_090000_live")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(#"{"title": "Live", "mode": "call", "started_at": "2026-11-28T09:00:00Z"}"#.utf8)
            .write(to: url.appendingPathComponent("meeting.json"))
        try wav(seconds: 5).write(to: url.appendingPathComponent("far_remote.wav"))

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let deleted = await library.delete(key: "2026-11-28_090000_live")
        #expect(!deleted)
        #expect(library.message == "This meeting is still being recorded. Try again when the recording has stopped.")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func summarizeWritesNotesShownInTheDetail() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "summary.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)
        try? FileManager.default.removeItem(at: url.appendingPathComponent("notes.md"))

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        let key = "business/" + Self.folderName
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting(key)
        #expect(library.detailNotesForTesting == "There is no summary yet.")
        await library.summarize(key: key).value
        await library.waitForSummariesForTesting()
        let notes = try #require(library.detailNotesForTesting)
        #expect(notes.contains("We agreed."))
        #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent("notes.md").path))
        let methods = StubURLProtocol.requests(host: host).map { "\($0.method) \($0.url.path)" }
        #expect(methods.first == "POST /v1/summaries")
        #expect(methods.last == "DELETE /v1/jobs/\(LibraryEarmark.jobID)")
    }

    // MARK: Step 24e

    @Test func deleteRecordingRemovesAudioAndHidesTheItem() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "audio.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)
        try Data(count: 8).write(to: url.appendingPathComponent("monitor_stereo.wav"))
        let record = try Data(contentsOf: url.appendingPathComponent("meeting.json"))
        let key = "business/" + Self.folderName

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.canDeleteRecordingForTesting(key: key) == true)
        await library.selectAndWaitForTesting(key)
        #expect(library.detailPlaybackFileNamesForTesting == ["far_remote.wav"])

        let removed = await library.deleteRecording(key: key)
        #expect(removed)
        #expect(library.message == nil)
        await library.refreshAndWaitForTesting()
        await library.openDetailTask?.value
        let left = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
        #expect(left == ["meeting.json", "notes.md", "transcript.json", "transcript.md"])
        #expect(try Data(contentsOf: url.appendingPathComponent("meeting.json")) == record)
        #expect(library.canDeleteRecordingForTesting(key: key) == false)
        #expect(library.detailPlaybackFileNamesForTesting.isEmpty)
        #expect(library.detailNotesForTesting == Self.notesText)
        #expect(library.selection == key)
        #expect(StubURLProtocol.requests(host: host).isEmpty)

        let again = await library.deleteRecording(key: key)
        #expect(!again)
        #expect(library.message == "This meeting's audio was already removed.")
    }

    @Test func deleteRecordingOfferedOnlyWithTranscriptAndAudio() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "offer.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let plain = try cliMeeting(folders, name: "2026-11-20_140000_plain")
        let untranscribed = try cliMeeting(folders, name: "2026-11-20_130000_raw", transcribed: false)
        let withJob = try cliMeeting(folders, name: "2026-11-20_120000_job")
        try Data("{}".utf8).write(to: withJob.appendingPathComponent(".earmark.json"))
        let noAudio = try cliMeeting(folders, name: "2026-11-20_110000_gone")
        try FileManager.default.removeItem(at: noAudio.appendingPathComponent("far_remote.wav"))

        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.canDeleteRecordingForTesting(key: "business/" + plain.lastPathComponent) == true)
        #expect(library.canDeleteRecordingForTesting(key: "business/" + untranscribed.lastPathComponent) == false)
        #expect(library.canDeleteRecordingForTesting(key: "business/" + withJob.lastPathComponent) == false)
        #expect(library.canDeleteRecordingForTesting(key: "business/" + noAudio.lastPathComponent) == false)
        #expect(library.canDeleteRecordingForTesting(key: "business/missing") == nil)

        let refused = await library.deleteRecording(key: "business/" + untranscribed.lastPathComponent)
        #expect(!refused)
        #expect(library.message == "The recording is kept until the meeting has a transcript.")
        #expect(FileManager.default.fileExists(atPath: untranscribed.appendingPathComponent("far_remote.wav").path))
        let jobRefused = await library.deleteRecording(key: "business/" + withJob.lastPathComponent)
        #expect(!jobRefused)
        #expect(library.message == "This meeting is being transcribed. Try again when it is finished.")
        #expect(FileManager.default.fileExists(atPath: withJob.appendingPathComponent("far_remote.wav").path))
    }

    @Test func detailListsPlaybackFiles() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "files.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let url = try cliMeeting(folders)
        try wav(seconds: 5).write(to: url.appendingPathComponent("near_me.wav"))
        try Data(count: 8).write(to: url.appendingPathComponent("monitor_stereo.wav"))
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.selectAndWaitForTesting("business/" + Self.folderName)
        #expect(library.detailPlaybackFileNamesForTesting == ["far_remote.wav", "near_me.wav"])
    }

    @Test func seekSecondsFromDetail() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "seek.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        try cliMeeting(folders)
        let library = model(folders, host: host)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.seekSeconds(atTranscriptIndex: 0) == nil)
        await library.selectAndWaitForTesting("business/" + Self.folderName)
        let text = try #require(library.detailTranscriptForTesting)
        #expect(library.seekSeconds(atTranscriptIndex: 0) == 1.0)
        #expect(library.seekSeconds(atTranscriptIndex: 10) == 1.0)
        let second = (text as NSString).range(of: "[00:00:04]").location
        #expect(second != NSNotFound)
        #expect(library.seekSeconds(atTranscriptIndex: second + 3) == 4.0)
        #expect(library.seekSeconds(atTranscriptIndex: 14) == nil)
        #expect(library.seekSeconds(atTranscriptIndex: -1) == nil)
    }
}
