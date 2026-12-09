import Foundation
import Testing
import EarshotCore

/// The inputs of Tests/Fixtures/link-meeting (plan 6.3).
enum LinkMeetingFixture {
    static let folderName = "2026-12-08_100000_the-roadmap-explained"
    static let id = "6F1C2D8E-0A4B-4C5D-9E7F-112233445566"
    static let zone = TimeZone(identifier: "Europe/Berlin")!
    static let addedAt = Date(timeIntervalSince1970: 1_796_720_400)        // 2026-12-08T09:00:00Z
    static let madeAt = Date(timeIntervalSince1970: 1_796_720_400 + 607)   // 2026-12-08T09:10:07Z

    static var link: LinkAddress {
        guard case .success(let link) = LinkAddress.check("https://youtu.be/k3Jx9Qp2LmA") else { fatalError("link") }
        return link
    }

    static func result(title: String? = "The roadmap, explained", source: String? = "youtube",
                       duration: Double? = 9.8) throws -> LinkResult {
        var object = try #require(JSONSerialization.jsonObject(
            with: try ContractExamples.data("link-job-done")) as? [String: Any])
        object["title"] = title ?? NSNull()
        object["source"] = source ?? NSNull()
        object["duration_s"] = duration ?? NSNull()
        let job = try JSONDecoder().decode(EarmarkJob.self, from: JSONSerialization.data(withJSONObject: object))
        let transcript = try JSONDecoder().decode(EarmarkTranscript.self, from: Data(("""
        {"job_id": "9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90", "language": "en", "duration_s": 9.8,
         "segments": [{"start": 0.0, "end": 4.2, "text": "Here is the roadmap."},
                      {"start": 4.2, "end": 9.8, "text": "It has three parts."}], "warnings": []}
        """).utf8))
        return LinkResult(job: job, transcript: transcript)
    }

    static func record(_ result: LinkResult, context: MeetingContext? = .business) -> MeetingRecord {
        MeetingRecord.newLink(
            title: LinkTitle.title(result.job.title, link: link), link: link,
            source: LinkMeeting.safeSource(result.job.source), context: context, addedAt: addedAt, madeAt: madeAt,
            durationSeconds: result.job.durationSeconds ?? result.transcript.durationSeconds, timeZone: zone)
    }

    static func transcript(_ result: LinkResult) -> TranscriptDocument {
        LinkMeeting.transcript(title: LinkTitle.title(result.job.title, link: link), result: result,
                               requestedLanguage: "en",
                               generatedAt: MeetingTime.isoSeconds(madeAt, timeZone: zone))
    }

    static var fixtureDirectory: URL {
        RepoFiles.fixtures.appendingPathComponent("link-meeting").appendingPathComponent(folderName)
    }
}

struct LinkMeetingTests {
    private func withRoot(_ body: (URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func fixtureBytes(_ name: String) throws -> Data {
        try Data(contentsOf: LinkMeetingFixture.fixtureDirectory.appendingPathComponent(name))
    }

    private func written(_ root: URL, result: LinkResult? = nil) throws -> MeetingFolder {
        let result = try result ?? LinkMeetingFixture.result()
        return try LinkMeeting.write(id: LinkMeetingFixture.id, name: LinkMeetingFixture.folderName,
                                     record: LinkMeetingFixture.record(result),
                                     transcript: LinkMeetingFixture.transcript(result), root: root,
                                     protect: { _ in })
    }

    @Test func fixtureBytesMatch() throws {
        try withRoot { root in
            let folder = try written(root)
            #expect(folder.name == LinkMeetingFixture.folderName)
            for name in ["meeting.json", "transcript.json", "transcript.md"] {
                let actual = try Data(contentsOf: folder.fileURL(name))
                let expected = try fixtureBytes(name)
                #expect(actual == expected, Comment(rawValue: name))
            }
        }
    }

    @Test func recordFieldsAndOrder() throws {
        let record = LinkMeetingFixture.record(try LinkMeetingFixture.result())
        #expect(record.json.keys == ["title", "profile", "mode", "far_device", "near_device", "sample_rate",
                                     "far_channels", "near_channels", "started_at", "ended_at", "duration_sec",
                                     "stop_reason", "files", "context", "source_url", "source"])
        #expect(record.title == "The roadmap, explained")
        #expect(record.profile == "iphone")
        #expect(record.modeText == "link")
        #expect(record.mode == .link)
        for key in ["far_device", "near_device", "sample_rate", "far_channels", "near_channels", "stop_reason"] {
            #expect(record.json[key]?.isNull == true, Comment(rawValue: key))
        }
        #expect(record.startedAtText == "2026-12-08T10:00:00+0100")
        #expect(record.endedAtText == "2026-12-08T10:10:07+0100")
        #expect(record.durationSeconds == 9)
        let files = try #require(record.json["files"]?.objectValue)
        #expect(files.keys == ["far_remote", "near_me", "monitor_stereo"])
        #expect(files.entries.allSatisfy { $0.value.isNull })
        #expect(record.context == .business)
        #expect(record.sourceURL == "https://youtu.be/k3Jx9Qp2LmA")
        #expect(record.json["source"]?.stringValue == "youtube")
        #expect(record.isLink)
    }

    @Test func noAudioFile() throws {
        try withRoot { root in
            let folder = try written(root)
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
            #expect(names == ["meeting.json", "transcript.json", "transcript.md"])
            #expect(folder.audio(.far) == nil && folder.audio(.near) == nil)
            #expect(MeetingPlaybackFiles.files(in: folder.url).isEmpty)
        }
    }

    @Test func durationIsWholeSecondsOrNull() throws {
        func duration(_ value: Double?) -> JSONValue? {
            MeetingRecord.newLink(title: "t", link: LinkMeetingFixture.link, source: nil, context: nil,
                                  addedAt: LinkMeetingFixture.addedAt, madeAt: LinkMeetingFixture.madeAt,
                                  durationSeconds: value, timeZone: LinkMeetingFixture.zone).json["duration_sec"]
        }
        #expect(duration(9.8)?.numberValue?.intValue == 9)
        #expect(duration(3600.999)?.numberValue?.intValue == 3600)
        #expect(duration(0)?.numberValue?.intValue == 0)
        #expect(duration(0.4)?.numberValue?.intValue == 0)
        for bad in [nil, -1, Double.nan, Double.infinity] as [Double?] {
            #expect(duration(bad)?.isNull == true, Comment(rawValue: "\(String(describing: bad))"))
        }
    }

    @Test func durationFallsBackToTheTranscript() throws {
        let result = try LinkMeetingFixture.result(duration: nil)
        #expect(LinkMeetingFixture.record(result).durationSeconds == 9)
    }

    @Test func contextIsOnlyWrittenWhenGiven() throws {
        let result = try LinkMeetingFixture.result()
        #expect(LinkMeetingFixture.record(result, context: .personal).context == .personal)
        let none = LinkMeetingFixture.record(result, context: nil)
        #expect(none.json["context"] == nil)
        #expect(none.json.keys.suffix(2) == ["source_url", "source"])
    }

    @Test func addedTimeIsStartedAt() throws {
        let record = LinkMeetingFixture.record(try LinkMeetingFixture.result())
        #expect(record.startedAt == LinkMeetingFixture.addedAt)
        #expect(record.endedAt == LinkMeetingFixture.madeAt)
    }

    @Test func sourceIsKeptOnlyWhenSafe() {
        #expect(LinkMeeting.safeSource("youtube") == "youtube")
        #expect(LinkMeeting.safeSource("apple_podcasts") == "apple_podcasts")
        #expect(LinkMeeting.safeSource("url") == "url")
        #expect(LinkMeeting.safeSource("v2_9") == "v2_9")
        #expect(LinkMeeting.safeSource(String(repeating: "a", count: 32)) != nil)
        for bad in [nil, "", "YouTube", "you tube", "a-b", "../x", String(repeating: "a", count: 33), "ü", "a\nb", "<b>"] as [String?] {
            #expect(LinkMeeting.safeSource(bad) == nil, Comment(rawValue: "\(String(describing: bad))"))
        }
    }

    @Test func unsafeSourceIsWrittenAsNull() throws {
        let record = LinkMeetingFixture.record(try LinkMeetingFixture.result(source: "<script>"))
        #expect(record.json["source"]?.isNull == true)
        #expect(record.json.keys.last == "source")
    }

    @Test func readsBackThroughMeetingRecord() throws {
        try withRoot { root in
            let folder = try written(root)
            let record = try #require(try folder.readRecord())
            #expect(record.mode == .link)
            #expect(record.title == "The roadmap, explained")
            #expect(record.profile == "iphone")
            #expect(record.durationSeconds == 9)
            #expect(record.files == nil)   // far_remote is null, not a string
            #expect(folder.linkSource() == "https://youtu.be/k3Jx9Qp2LmA")
            #expect(folder.transcriptTitle() == "The roadmap, explained")
            // a recording's record has no link source
            let call = MeetingRecord.newRecording(
                title: "t", mode: .call, profile: "mac", farDevice: "d", nearDevice: nil, sampleRate: 16000,
                farChannels: 1, nearChannels: nil, startedAt: LinkMeetingFixture.addedAt, endedAt: nil,
                durationSeconds: nil, stopReason: nil, files: .init(farRemote: "far_remote.flac"),
                timeZone: LinkMeetingFixture.zone)
            #expect(!call.isLink && call.sourceURL == nil)
            #expect(MeetingMode(rawValue: "link") == .link && MeetingMode.link.rawValue == "link")
        }
    }

    @Test func transcriptSpeakerIsSPEAKER() throws {
        let document = LinkMeetingFixture.transcript(try LinkMeetingFixture.result())
        #expect(document.segments.map(\.speaker) == ["SPEAKER", "SPEAKER"])
        #expect(document.language == "en")
        #expect(document.title == "The roadmap, explained")
        #expect(document.markdown(folderName: "x").hasPrefix("# Transcript - The roadmap, explained\n"))
    }

    // MARK: Folder names

    @Test func folderNameFromTitleSlug() throws {
        try withRoot { root in
            let name = try LinkMeeting.freeName(in: root, addedAt: LinkMeetingFixture.addedAt,
                                                title: "The roadmap, explained", timeZone: LinkMeetingFixture.zone)
            #expect(name == LinkMeetingFixture.folderName)
            // only a-z, 0-9, "-" and "_" reach a path
            let odd = try LinkMeeting.freeName(in: root, addedAt: LinkMeetingFixture.addedAt,
                                               title: "../..\u{202E}/Ünï <b>x</b>", timeZone: LinkMeetingFixture.zone)
            #expect(!odd.contains("/") && !odd.contains("\u{202E}") && !odd.contains("<"))
            #expect(MeetingFolderName(parsing: odd) != nil)
        }
    }

    @Test func collisionTakesTheNextName() throws {
        try withRoot { root in
            for expected in [LinkMeetingFixture.folderName, LinkMeetingFixture.folderName + "-2",
                             LinkMeetingFixture.folderName + "-3"] {
                let name = try LinkMeeting.freeName(in: root, addedAt: LinkMeetingFixture.addedAt,
                                                    title: "The roadmap, explained", timeZone: LinkMeetingFixture.zone)
                #expect(name == expected)
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name),
                                                        withIntermediateDirectories: false)
            }
        }
    }

    @Test func allNamesTakenThrows() throws {
        try withRoot { root in
            let base = MeetingFolderName(startedAt: LinkMeetingFixture.addedAt, title: "x",
                                         timeZone: LinkMeetingFixture.zone)
            for n in 1...99 {
                let name = (n == 1 ? base : base.withCollisionSuffix(n)).description
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name),
                                                        withIntermediateDirectories: false)
            }
            #expect(throws: MeetingFolderError.self) {
                try LinkMeeting.freeName(in: root, addedAt: LinkMeetingFixture.addedAt, title: "x",
                                         timeZone: LinkMeetingFixture.zone)
            }
        }
    }

    @Test func noTitleUsesTheHost() throws {
        for title in [nil, "", "  \n ", "\u{202E}"] as [String?] {
            let result = try LinkMeetingFixture.result(title: title)
            #expect(LinkTitle.title(result.job.title, link: LinkMeetingFixture.link) == "youtu.be")
            #expect(LinkMeetingFixture.record(result).title == "youtu.be")
        }
    }

    // MARK: Writing

    @Test func writeProtectsTheStagingFolderFirstAndLeavesNothingBehind() throws {
        try withRoot { root in
            let protectedBefore = Locked<[Bool]>([])
            let result = try LinkMeetingFixture.result()
            _ = try LinkMeeting.write(id: LinkMeetingFixture.id, name: LinkMeetingFixture.folderName,
                                      record: LinkMeetingFixture.record(result),
                                      transcript: LinkMeetingFixture.transcript(result), root: root,
                                      protect: { url in
                protectedBefore.append(url.lastPathComponent == ".link-" + LinkMeetingFixture.id
                                       && ((try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty ?? false))
            })
            #expect(protectedBefore.value == [true])
            #expect(TestEnv.contents(root) == [LinkMeetingFixture.folderName])
        }
    }

    @Test func failedProtectRemovesTheStagingFolder() throws {
        try withRoot { root in
            struct Refused: Error {}
            let result = try LinkMeetingFixture.result()
            #expect(throws: Refused.self) {
                try LinkMeeting.write(id: LinkMeetingFixture.id, name: LinkMeetingFixture.folderName,
                                      record: LinkMeetingFixture.record(result),
                                      transcript: LinkMeetingFixture.transcript(result), root: root,
                                      protect: { _ in throw Refused() })
            }
            #expect(TestEnv.contents(root).isEmpty)
        }
    }

    @Test func existingTargetIsNeverReplaced() throws {
        try withRoot { root in
            let target = root.appendingPathComponent(LinkMeetingFixture.folderName)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            try Data("keep".utf8).write(to: target.appendingPathComponent("meeting.json"))
            let result = try LinkMeetingFixture.result()
            var thrown: (any Error)?
            do {
                _ = try LinkMeeting.write(id: LinkMeetingFixture.id, name: LinkMeetingFixture.folderName,
                                          record: LinkMeetingFixture.record(result),
                                          transcript: LinkMeetingFixture.transcript(result), root: root,
                                          protect: { _ in })
            } catch { thrown = error }
            #expect((thrown as? CocoaError)?.code == .fileWriteFileExists)
            #expect(try String(contentsOf: target.appendingPathComponent("meeting.json"), encoding: .utf8) == "keep")
            #expect(TestEnv.contents(root) == [LinkMeetingFixture.folderName])
        }
    }

    @Test func leftoverStagingIsReplaced() throws {
        try withRoot { root in
            let staging = root.appendingPathComponent(".link-" + LinkMeetingFixture.id)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: staging.appendingPathComponent("stale.txt"))
            let folder = try written(root)
            #expect(TestEnv.contents(root) == [LinkMeetingFixture.folderName])
            #expect(!FileManager.default.fileExists(atPath: folder.fileURL("stale.txt").path))
        }
    }

    @Test func isMadeNeedsTheSameLink() throws {
        try withRoot { root in
            #expect(!LinkMeeting.isMade(name: LinkMeetingFixture.folderName, link: LinkMeetingFixture.link, root: root))
            _ = try written(root)
            #expect(LinkMeeting.isMade(name: LinkMeetingFixture.folderName, link: LinkMeetingFixture.link, root: root))
            guard case .success(let other) = LinkAddress.check("https://youtu.be/other") else { return }
            #expect(!LinkMeeting.isMade(name: LinkMeetingFixture.folderName, link: other, root: root))
            #expect(!LinkMeeting.isMade(name: "../x", link: LinkMeetingFixture.link, root: root))
            #expect(!LinkMeeting.isMade(name: "", link: LinkMeetingFixture.link, root: root))
        }
    }

    @Test func sweepRemovesStagingOfOtherIds() throws {
        try withRoot { root in
            for id in ["A", "B", "C"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(".link-\(id)"),
                                                        withIntermediateDirectories: true)
            }
            try FileManager.default.createDirectory(at: root.appendingPathComponent(".other"),
                                                    withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("2026-12-08_100000_x"),
                                                    withIntermediateDirectories: true)
            LinkMeeting.sweepStaging(in: root, keeping: ["B"])
            #expect(TestEnv.contents(root).sorted() == [".link-B", ".other", "2026-12-08_100000_x"])
        }
    }
}

/// A value two closures can share in a test.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func set(_ value: Value) { lock.withLock { stored = value } }
}

extension Locked where Value: RangeReplaceableCollection {
    func append(_ element: Value.Element) { lock.withLock { stored.append(element) } }
    func append<S: Sequence>(contentsOf elements: S) where S.Element == Value.Element {
        lock.withLock { stored.append(contentsOf: elements) }
    }
}
