import Foundation
import Testing
@testable import EarshotiOS

/// What the stub earmark answers to a link: whoami says `version`, POST /v1/links answers `post`,
/// the job is done at once, and the rest of the job's routes answer as a finished link job does.
/// Outside the test suite, so the closure it returns touches no main-actor state.
enum LinkEarmark {
    static let jobID = "9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90"
    static let json = ["Content-Type": "application/json"]

    static func handler(version: String = "1.5",
                        post: StubURLProtocol.Behavior? = nil) -> StubURLProtocol.Handler {
        return { request in
            let path = request.url.path
            switch (request.method, path) {
            case ("GET", "/v1/whoami"):
                return .answer(status: 200, headers: json,
                               body: Data(#"{"label":"operator","api_version":"\#(version)"}"#.utf8))
            case ("POST", "/v1/links"):
                return post ?? .answer(status: 202, headers: json,
                                       body: Data(#"{"job_id":"\#(jobID)","status":"queued"}"#.utf8))
            case ("GET", "/v1/jobs/\(jobID)"):
                return .answer(status: 200, headers: json, body: Data(
                    #"{"job_id":"\#(jobID)","kind":"transcription","status":"done","language":"en","duration_s":9.8,"source":"youtube","title":"The roadmap, explained"}"#.utf8))
            case ("GET", "/v1/jobs/\(jobID)/transcript"):
                return .answer(status: 200, headers: json, body: Data(
                    #"{"job_id":"\#(jobID)","language":"en","duration_s":9.8,"segments":[{"start":0.0,"end":4.2,"text":"Here is the roadmap."}],"warnings":[]}"#.utf8))
            case ("DELETE", "/v1/jobs/\(jobID)"):
                return .answer(status: 200, headers: json, body: Data(
                    #"{"job_id":"\#(jobID)","status":"done","purged_at":"2026-12-08T09:30:00Z"}"#.utf8))
            default:
                return .answer(status: 404)
            }
        }
    }
}

/// Add Link over the real URLSession transport and the stub protocol, and real files:
/// nothing leaves the process. Tests wait on the model's own idle point, never on time.
@MainActor @Suite(.serialized) struct LinkWiringTests {
    private static let tokenText = "test-token-not-real-0004"
    private static let linkText = "https://youtu.be/k3Jx9Qp2LmA"
    private static let jobID = LinkEarmark.jobID
    private static let json = LinkEarmark.json
    private static let unsupportedText = "This earmark cannot transcribe links yet. Update earmark, then tap Retry."

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-links-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func remove(_ root: URL) {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func calls(_ host: String) -> [String] {
        StubURLProtocol.requests(host: host).map { $0.method + " " + $0.url.path }
    }

    private func visibleFolders(_ root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    private func record(_ root: URL, _ folder: String) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent(folder).appendingPathComponent("meeting.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The files of a link meeting, written by hand in the CLI's shape.
    @discardableResult
    private func writeLinkFolder(in root: URL, name: String = "2026-12-08_100000_the-roadmap-explained") throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = #"""
        {"title": "The roadmap, explained", "profile": "iphone", "mode": "link", "far_device": null,
         "near_device": null, "sample_rate": null, "far_channels": null, "near_channels": null,
         "started_at": "2026-12-08T10:00:00+0100", "ended_at": "2026-12-08T10:10:07+0100", "duration_sec": 9,
         "stop_reason": null, "files": {"far_remote": null, "near_me": null, "monitor_stereo": null},
         "context": "business", "source_url": "https://youtu.be/k3Jx9Qp2LmA", "source": "youtube"}
        """#
        try Data(record.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        try Data(#"{"schema": 1, "segments": [{"speaker": "SPEAKER", "start": 0.0, "end": 4.2, "text": "Here is the roadmap."}]}"#.utf8)
            .write(to: folder.appendingPathComponent("transcript.json"))
        try Data("# Transcript - The roadmap, explained\n\n**[00:00:00] SPEAKER:** Here is the roadmap.\n\n".utf8)
            .write(to: folder.appendingPathComponent("transcript.md"))
        return folder
    }

    // MARK: Sending

    @Test func addSendsTheLinkAndMakesAMeeting() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let host = "add.links.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler())
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText, glossary: "Alex, earmark", language: "en")
        let typed = "  \(Self.linkText)\n"
        #expect(await links.add(typed) == .added)
        await links.waitForIdleForTesting()

        let folders = visibleFolders(root)
        #expect(folders.count == 1)
        let name = try #require(folders.first)
        #expect(name.hasSuffix("_the-roadmap-explained"))
        let record = try record(root, name)
        #expect(record["mode"] as? String == "link")
        #expect(record["source_url"] as? String == Self.linkText)
        #expect(record["title"] as? String == "The roadmap, explained")
        #expect(record["context"] as? String == "business")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(name).path).sorted()
        #expect(files == ["meeting.json", "transcript.json", "transcript.md"])
        #expect(links.ledgerTextForTesting() == #"{"links":[],"schema":1}"#)
        #expect(links.rows.isEmpty)

        let job = "/v1/jobs/" + Self.jobID
        #expect(calls(host) == ["GET /v1/whoami", "POST /v1/links", "GET " + job, "GET " + job,
                                "GET " + job + "/transcript", "DELETE " + job])
        let post = try #require(StubURLProtocol.requests(host: host).first { $0.method == "POST" })
        #expect(post.header("Authorization") == "Bearer " + Self.tokenText)
        let body = try #require(JSONSerialization.jsonObject(with: post.body) as? [String: Any])
        #expect(Set(body.keys) == ["url", "initial_prompt", "language"])
        #expect(body["url"] as? String == Self.linkText)
        #expect(body["initial_prompt"] as? String == "Alex, earmark")
        #expect(body["language"] as? String == "en")
    }

    @Test func oldEarmarkShowsTheFixedMessage() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let host = "old.links.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler(version: "1.4"))
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText)
        #expect(await links.add(Self.linkText) == .added)
        await links.waitForIdleForTesting()
        #expect(links.rows.map(\.statusText) == [Self.unsupportedText])
        #expect(links.rows.first?.canRetry == true && links.rows.first?.isFailure == true)
        #expect(calls(host) == ["GET /v1/whoami"])

        await links.runPassAndWaitForTesting()
        #expect(links.rows.map(\.statusText) == [Self.unsupportedText])
        #expect(calls(host) == ["GET /v1/whoami"])
        #expect(visibleFolders(root).isEmpty)
    }

    @Test func refusalTextIsShownVerbatim() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let host = "refused.links.example.invalid"
        let text = "This links to a whole show. Share a single episode instead."
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler(post: .answer(
            status: 422, headers: Self.json, body: Data(#"{"detail": "\#(text)"}"#.utf8))))
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText)
        #expect(await links.add(Self.linkText) == .added)
        await links.waitForIdleForTesting()
        #expect(links.rows.map(\.statusText) == [text])
        #expect(links.rows.first?.title == "youtu.be")
        #expect(calls(host) == ["GET /v1/whoami", "POST /v1/links"])
    }

    @Test func relaunchResumesAWaitingLink() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let host = "resume.links.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler())
        defer { StubURLProtocol.unregister(host: host) }
        let key = try #require(LinkModel.requestKeyForTesting(link: Self.linkText))
        let ledger = #"""
        {"links":[{"added_at":"2026-12-08T09:00:00Z","context":"business","folder":null,
        "id":"6F1C2D8E-0A4B-4C5D-9E7F-112233445566","initial_prompt":null,
        "job":{"job_id":"\#(Self.jobID)","key":"\#(key)","phase":"waiting","resubmits":0,
        "started_at":"2026-12-08T09:00:00Z","submitted_at":"2026-12-08T09:00:01Z"},
        "language":null,"url":"\#(Self.linkText)"}],"schema":1}
        """#.replacingOccurrences(of: "\n", with: "")
        try Data(ledger.utf8).write(to: root.appendingPathComponent(".earshot-links.json"))

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText)
        await links.runPassAndWaitForTesting()
        #expect(visibleFolders(root).count == 1)
        #expect(!calls(host).contains("POST /v1/links"))
        #expect(!calls(host).contains("GET /v1/whoami"))
        #expect(links.ledgerTextForTesting() == #"{"links":[],"schema":1}"#)
    }

    @Test func addRefusesNonHTTPAndSendsNothing() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let host = "refuse.links.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler(post: .answer(
            status: 422, headers: Self.json, body: Data(#"{"detail": "no"}"#.utf8))))
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText)
        #expect(await links.add("youtu.be/x") == .refused("SoundMargin sends links that start with https:// or http://."))
        #expect(StubURLProtocol.requests(host: host).isEmpty)
        #expect(links.ledgerTextForTesting() == nil)
        #expect(links.canAdd("youtu.be/x") == false && links.canAdd(Self.linkText))
        #expect(links.inputMessage("") == nil)
        #expect(links.inputMessage("youtu.be/x") == "SoundMargin sends links that start with https:// or http://.")

        // the same link twice, while the first is still in the list (a refusal stays there)
        #expect(await links.add(Self.linkText) == .added)
        await links.waitForIdleForTesting()
        #expect(await links.add(Self.linkText) == .refused("This link is already in the list."))
        #expect(calls(host).filter { $0 == "POST /v1/links" }.count == 1)
    }

    // MARK: Readers

    @Test func linkRowAndMenu() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let name = "2026-12-08_100000_the-roadmap-explained"
        try writeLinkFolder(in: root, name: name)
        let recorder = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        await recorder.refreshList()
        let row = try #require(recorder.rowForTesting(folderName: name))
        #expect(row.isLink)
        #expect(row.kindText == "Link")
        #expect(!row.audioRemoved && !row.hasAudio && row.hasTranscript)
        #expect(row.title == "The roadmap, explained")
        let menu = recorder.rowMenuForTesting(folderName: name, transcriptionInFlight: false)
        #expect(menu == ["Open Transcript", "Rename", "Share", "Delete Meeting"])
    }

    @Test func shareChoicesForALink() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let name = "2026-12-08_100000_the-roadmap-explained"
        try writeLinkFolder(in: root, name: name)
        let share = ShareModel.forTesting(root: root, outgoing: root.deletingLastPathComponent()
            .appendingPathComponent("Outgoing", isDirectory: true))
        let choices = await share.choices(folderName: name)
        #expect(choices.refusal == nil)
        #expect(choices.canSendBundle && choices.canShareText)
        #expect(!choices.hasAudio && !choices.audioRemoved)
    }

    @Test func linkSourceForTheMeetingScreen() async throws {
        let root = try makeRoot()
        defer { remove(root) }
        let linkName = "2026-12-08_100000_the-roadmap-explained"
        try writeLinkFolder(in: root, name: linkName)
        let recorded = root.appendingPathComponent("2026-11-28_090000_weekly", isDirectory: true)
        try FileManager.default.createDirectory(at: recorded, withIntermediateDirectories: true)
        try Data(#"{"title": "Weekly", "mode": "in-person", "started_at": "2026-11-28T09:00:00Z"}"#.utf8)
            .write(to: recorded.appendingPathComponent("meeting.json"))
        let library = LibraryModel.forTesting(root: root)
        #expect(await library.linkSource(folderName: linkName) == Self.linkText)
        #expect(await library.linkSource(folderName: "2026-11-28_090000_weekly") == nil)
        #expect(await library.linkSource(folderName: "missing") == nil)
        #expect(await library.linkSource(folderName: "../x") == nil)
    }
}
