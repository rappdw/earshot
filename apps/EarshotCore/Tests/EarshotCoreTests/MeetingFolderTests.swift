import Foundation
import Testing
import EarshotCore

struct MeetingFolderTests {
    private let start = utc(1795852800)   // 2026-11-28T08:00:00Z

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
    }

    // MARK: Creating

    @Test func createMakesParentAndFolder() throws {
        try withDirectory { dir in
            let parent = dir.appendingPathComponent("a/b", isDirectory: true)
            let folder = try MeetingFolder.create(in: parent, startedAt: start, title: "Weekly Sync", timeZone: zone(3600))
            #expect(folder.name == "2026-11-28_090000_weekly-sync")
            #expect(folder.parsedName?.slug == "weekly-sync")
            #expect(isDirectory(folder.url))
            #expect(folder.url.deletingLastPathComponent().standardizedFileURL.path == parent.standardizedFileURL.path)
        }
    }

    @Test func createNeverReusesAnExistingFolder() throws {
        try withDirectory { dir in
            let first = try MeetingFolder.create(in: dir, startedAt: start, title: "Sync", timeZone: zone(0))
            try Data("keep".utf8).write(to: first.fileURL("meeting.json"))
            let second = try MeetingFolder.create(in: dir, startedAt: start, title: "Sync", timeZone: zone(0))
            #expect(second.name == "2026-11-28_080000_sync-2")
            try Data("keep2".utf8).write(to: second.fileURL("meeting.json"))
            let third = try MeetingFolder.create(in: dir, startedAt: start, title: "Sync", timeZone: zone(0))
            #expect(third.name == "2026-11-28_080000_sync-3")
            #expect(TestEnv.contents(third.url).isEmpty)
            #expect(try fileBytes(first.fileURL("meeting.json")) == Data("keep".utf8))
            #expect(try fileBytes(second.fileURL("meeting.json")) == Data("keep2".utf8))
            let bare1 = try MeetingFolder.create(in: dir, startedAt: start, title: nil, timeZone: zone(0))
            let bare2 = try MeetingFolder.create(in: dir, startedAt: start, title: nil, timeZone: zone(0))
            #expect(bare1.name == "2026-11-28_080000")
            #expect(bare2.name == "2026-11-28_080000_2")
        }
    }

    @Test func createTreatsAFileAsTaken() throws {
        try withDirectory { dir in
            try Data("x".utf8).write(to: dir.appendingPathComponent("2026-11-28_080000"))
            let folder = try MeetingFolder.create(in: dir, startedAt: start, title: nil, timeZone: zone(0))
            #expect(folder.name == "2026-11-28_080000_2")
        }
    }

    @Test func createGivesUpAfter99() throws {
        try withDirectory { dir in
            let base = MeetingFolderName(startedAt: start, title: "x", timeZone: zone(0))
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(base.description), withIntermediateDirectories: false)
            for n in 2...99 {
                try FileManager.default.createDirectory(at: dir.appendingPathComponent(base.withCollisionSuffix(n).description),
                                                        withIntermediateDirectories: false)
            }
            #expect(throws: MeetingFolderError.nameTaken(base.description)) {
                try MeetingFolder.create(in: dir, startedAt: start, title: "x", timeZone: zone(0))
            }
            #expect(TestEnv.contents(dir).count == 99)
        }
    }

    // MARK: meeting.json

    @Test func readRecordMissingIsNil() throws {
        try withDirectory { dir in
            let record = try MeetingFolder(url: dir).readRecord()
            let transcript = try MeetingFolder(url: dir).readTranscript()
            #expect(record == nil)
            #expect(transcript == nil)
        }
    }

    @Test func readRecordInvalidJSONThrowsUnreadable() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let secret = "Quarterly layoff plan"
            let bodies: [Data] = [
                Data("{\"title\": \"\(secret)\"".utf8),
                Data("[\"\(secret)\"]".utf8),
                Data([0x7B, 0x22, 0xFF, 0x22, 0x7D]),
                Data([0xEF, 0xBB, 0xBF] + Array("{\"title\": \"\(secret)\"}".utf8)),
            ]
            for body in bodies {
                try body.write(to: dir.appendingPathComponent("meeting.json"))
                do {
                    _ = try folder.readRecord()
                    Issue.record("expected an error")
                } catch let error as MeetingFolderError {
                    guard case .unreadable(let file, _) = error else { Issue.record("wrong case"); continue }
                    #expect(file == "meeting.json")
                    #expect(!error.description.contains(secret))
                } catch {
                    Issue.record("wrong error type \(type(of: error))")
                }
                #expect(folder.transcriptTitle() == "")
                #expect(!folder.isInPerson())
            }
        }
    }

    @Test func writeRecordRoundTrips() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let record = try MeetingRecord(data: try MeetingFixtures.data("cli/call/meeting.json"))
            try folder.writeRecord(record)
            try MeetingFixtures.expect(try fileBytes(folder.fileURL("meeting.json")), equals: "cli/call/meeting.json")
            #expect(try folder.readRecord() == record)
            #expect(folder.transcriptTitle() == "Weekly \"sync\" \\ plan2")
            #expect(!folder.isInPerson())
        }
    }

    @Test func transcriptTitleIsStripped() throws {
        try withDirectory { dir in
            try Data("{\"title\": \" \\u3000Plan\\n\"}".utf8).write(to: dir.appendingPathComponent("meeting.json"))
            #expect(MeetingFolder(url: dir).transcriptTitle() == "Plan")
            try Data("{\"title\": 5}".utf8).write(to: dir.appendingPathComponent("meeting.json"))
            #expect(MeetingFolder(url: dir).transcriptTitle() == "")
        }
    }

    @Test func readTranscriptRoundTripsWhatWriteTranscriptWrote() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let c = try #require(try MeetingFixtures.cases("writer").first)
            try folder.writeTranscript(MeetingFixtures.writerDocument(c, title: "T"))
            let read = try #require(try folder.readTranscript())
            #expect(read.title == "T")
            #expect(read.segments.count == c.array("segments").count)
            try Data("{".utf8).write(to: folder.fileURL("transcript.json"))
            #expect(throws: MeetingFolderError.self) { try folder.readTranscript() }
        }
    }

    // MARK: Atomicity: a hard link made before the write keeps the old bytes only if the file was replaced

    private func linkedOldBytes(_ file: URL, in dir: URL, tag: String) throws -> URL {
        try Data("old".utf8).write(to: file)
        let link = dir.appendingPathComponent("link-\(tag)")
        try hardLink(file, as: link)
        return link
    }

    @Test func writeRecordIsAtomic() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let link = try linkedOldBytes(folder.fileURL("meeting.json"), in: dir, tag: "m")
            try folder.writeRecord(MeetingRecord(json: JSONObject([("title", .string("x"))])))
            #expect(try fileBytes(link) == Data("old".utf8))
            #expect(try fileBytes(folder.fileURL("meeting.json")) != Data("old".utf8))
            #expect(!TestEnv.contents(dir).contains { $0.contains(".tmp-") })
        }
    }

    @Test func writeTranscriptIsAtomic() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let jsonLink = try linkedOldBytes(folder.fileURL("transcript.json"), in: dir, tag: "j")
            let mdLink = try linkedOldBytes(folder.fileURL("transcript.md"), in: dir, tag: "d")
            let doc = TranscriptDocument(title: "T", language: "en", languages: ChannelMap(), channels: TranscriptChannels(),
                                         warnings: [], generatedAt: "now", segments: [])
            try folder.writeTranscript(doc)
            #expect(try fileBytes(jsonLink) == Data("old".utf8))
            #expect(try fileBytes(mdLink) == Data("old".utf8))
            #expect(try fileBytes(folder.fileURL("transcript.json")) == Data(doc.jsonText().utf8))
            #expect(!TestEnv.contents(dir).contains { $0.contains(".tmp-") })
        }
    }

    @Test func writeTranscriptKeepsFirstFileWhenSecondFails() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            // a non-empty directory where transcript.md should go makes the second rename fail
            let blocker = folder.fileURL("transcript.md")
            try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: false)
            try Data("x".utf8).write(to: blocker.appendingPathComponent("inner"))
            let doc = TranscriptDocument(title: "T", language: "en", languages: ChannelMap(), channels: TranscriptChannels(),
                                         warnings: [], generatedAt: "now", segments: [])
            #expect(throws: (any Error).self) { try folder.writeTranscript(doc) }
            #expect(try fileBytes(folder.fileURL("transcript.json")) == Data(doc.jsonText().utf8))
            #expect(!TestEnv.contents(dir).contains { $0.contains(".tmp-") })
        }
    }

    @Test func writeNotesIsAtomic() throws {
        try withDirectory { dir in
            let folder = MeetingFolder(url: dir)
            let link = try linkedOldBytes(folder.fileURL("notes.md"), in: dir, tag: "n")
            try folder.writeNotes(EarmarkSummary(model: "m", text: "hello"), generatedAt: "t")
            #expect(try fileBytes(link) == Data("old".utf8))
            #expect(try fileBytes(folder.fileURL("notes.md")) == Data("hello\n\n---\n_generated by earshot (earmark/m) t_\n".utf8))
            #expect(!TestEnv.contents(dir).contains { $0.contains(".tmp-") })
        }
    }

    @Test func jobStateFileSaveIsAtomic() throws {
        // Step 04's writer is unchanged; this proves its Data.write(options: .atomic) replaces by rename.
        try withDirectory { dir in
            let state = JobState(key: "ddb7cfc0ce7f9260", phase: .waiting, jobID: TestEnv.jobID,
                                 startedAt: start, submittedAt: start)
            let slots: [MeetingJobStateFile.Slot] = [.transcription(channel: "far"), .summary]
            for (i, slot) in slots.enumerated() {
                let store = MeetingJobStateFile(folder: dir, slot: slot)
                let link = try linkedOldBytes(store.fileURL, in: dir, tag: "s\(i)")
                try store.save(state)
                #expect(try fileBytes(link) == Data("old".utf8))
                #expect(try store.load()?.jobID == TestEnv.jobID)
            }
        }
    }
}
