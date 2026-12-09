import Foundation
import Testing
import EarshotCore

/// Every reader of a meeting folder copes with a link item: no audio, mode "link".
struct LinkReadersTests {
    private static let name = LinkMeetingFixture.folderName
    private static let now = LinkMeetingFixture.madeAt.addingTimeInterval(86_400 * 400)

    /// A temp meetings root holding one link meeting under `parent` (a path below the root).
    private func withLink(under parent: String? = nil, _ body: (URL, MeetingFolder) throws -> Void) throws {
        let root = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var holder = root
        if let parent {
            holder = root.appendingPathComponent(parent, isDirectory: true)
            try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
        }
        let folder = try makeLink(in: holder)
        try body(root, folder)
    }

    private func makeLink(in parent: URL, id: String = LinkMeetingFixture.id,
                          context: MeetingContext? = .business) throws -> MeetingFolder {
        let result = try LinkMeetingFixture.result()
        return try LinkMeeting.write(id: id, name: Self.name, record: LinkMeetingFixture.record(result, context: context),
                                     transcript: LinkMeetingFixture.transcript(result), root: parent, protect: { _ in })
    }

    private func scan(_ root: URL) throws -> LibraryScan {
        try MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: LinkMeetingFixture.zone).scan()
    }

    private func entry(_ root: URL) throws -> LibraryEntry {
        try #require(try scan(root).entries.first)
    }

    private func tree(_ root: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        let walker = FileManager.default.enumerator(atPath: root.path)
        for case let path as String in walker ?? FileManager.default.enumerator(atPath: "/nonexistent")! {
            var isDirectory: ObjCBool = false
            let url = root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                out[path] = try? Data(contentsOf: url)
            } else {
                out[path + "/"] = Data()
            }
        }
        return out
    }

    // MARK: Library, iPhone

    @Test func scanListsItWithModeLink() throws {
        try withLink { root, _ in
            let scan = try scan(root)
            #expect(scan.problems.isEmpty && scan.entries.count == 1)
            let entry = try #require(scan.entries.first)
            #expect(entry.mode == .link)
            #expect(entry.title == "The roadmap, explained")
            #expect(entry.hasTranscript && !entry.hasAudio && entry.hasRecord && entry.hasEnded)
            #expect(entry.durationSeconds == 9)
            #expect(entry.recordContext == .business)
            #expect(entry.startedAt == LinkMeetingFixture.addedAt)
        }
    }

    @Test func neverPending() throws {
        try withLink { root, _ in
            let entries = try scan(root).entries
            #expect(LibraryPending.select(from: entries, now: Self.now, includeIgnored: true).meetings.isEmpty)
            #expect(!LibraryPending.isStillRecording(entries[0], now: LinkMeetingFixture.madeAt, recording: []))
            #expect(MacPendingList.make(from: try scan(root), now: Self.now, includeIgnored: true).rows.isEmpty)
        }
    }

    @Test func phoneRowHasNoAudioRemoved() throws {
        try withLink { root, _ in
            let row = try #require(MeetingListRow.rows(from: try scan(root), recordingFolder: nil).first)
            #expect(row.isLink)
            #expect(row.kindText == "Link" && LinkText.kind == "Link")
            #expect(!row.audioRemoved && !row.hasAudio && row.hasTranscript)
            #expect(row.recorderState == .none && row.canEdit)
            #expect(row.durationText == "0:09")
        }
    }

    @Test func recordingWithoutAudioStillSaysAudioRemoved() throws {
        // the existing meaning of "Audio removed" is unchanged for a recorded meeting
        try withLink { root, folder in
            var record = try #require(try folder.readRecord())
            record[field: "mode"] = .string("in-person")
            try folder.writeRecord(record)
            let row = try #require(MeetingListRow.rows(from: try scan(root), recordingFolder: nil).first)
            #expect(!row.isLink && row.kindText == "" && row.audioRemoved)
        }
    }

    @Test func rowMenuHasNoPlayOrDeleteRecording() throws {
        try withLink { root, _ in
            let row = try #require(MeetingListRow.rows(from: try scan(root), recordingFolder: nil).first)
            let items = MeetingRowMenu.items(canEdit: row.canEdit, hasTranscript: row.hasTranscript,
                                             hasAudio: row.hasAudio, hasTranscriptionJob: row.hasTranscriptionJob,
                                             transcriptionInFlight: false, recordingInProgress: false)
            #expect(items.map(\.action) == [.openTranscript, .rename, .share, .deleteMeeting])
        }
    }

    @Test func deleteRecordingRefusesNoAudio() throws {
        try withLink { _, folder in
            #expect(MeetingAudioRemoval.refusal(for: folder) == .noAudio)
        }
    }

    @Test func retentionLeavesItAlone() async throws {
        let root = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try makeLink(in: root)
        let entries = try scan(root).entries
        #expect(AudioRetention.expiredAudio(in: entries, now: Self.now, days: 1).isEmpty)
        let before = tree(root)
        let retention = PhoneAudioRetention(root: root, clock: FakeClock(start: Self.now),
                                            timeZone: LinkMeetingFixture.zone,
                                            logger: AppLogger(category: "t", sink: MemoryLogSink()))
        let report = try #require(await retention.sweepIfDue(days: 1))
        #expect(report.deletedFiles == 0 && report.meetings.isEmpty)
        #expect(tree(root) == before)
    }

    @Test func playbackFilesAreEmpty() throws {
        try withLink { _, folder in
            #expect(MeetingPlaybackFiles.files(in: folder.url).isEmpty)
        }
    }

    @Test func searchFindsItsWords() throws {
        try withLink { root, _ in
            let results = try MeetingSearchRows.search("roadmap", root: root, timeZone: LinkMeetingFixture.zone,
                                                       isCancelled: { false })
            let row = try #require(MeetingSearchRows.rows(from: results).first)
            #expect(row.isLink && row.hasTranscript)
            #expect(row.title == "The roadmap, explained")
            #expect(row.snippet == "[00:00:00] Here is the roadmap.")
            let other = try MeetingSearchRows.search("zzzz", root: root, timeZone: LinkMeetingFixture.zone,
                                                     isCancelled: { false })
            #expect(MeetingSearchRows.rows(from: other).isEmpty)
        }
    }

    @Test func summaryInputReadsIt() throws {
        try withLink { _, folder in
            let input = try #require(try folder.summaryInput())
            #expect(input.contains("**[00:00:00] SPEAKER:** Here is the roadmap."))
        }
    }

    @Test func warmRuleWantsIt() throws {
        try withLink { _, folder in
            #expect(SummaryWarmRule.wantsWarm(folder))
            try Data("notes".utf8).write(to: folder.fileURL("notes.md"))
            #expect(!SummaryWarmRule.wantsWarm(folder))
        }
    }

    @Test func shareChoicesHaveNoAudioRemoved() throws {
        try withLink { _, folder in
            let choices = MeetingShare.choices(for: folder)
            #expect(choices.refusal == nil && choices.canSendBundle && choices.canShareText)
            #expect(!choices.hasAudio && !choices.audioRemoved)
        }
        // a recorded meeting without audio still says it
        try withLink { _, folder in
            var record = try #require(try folder.readRecord())
            record[field: "mode"] = .string("call")
            try folder.writeRecord(record)
            #expect(MeetingShare.choices(for: folder).audioRemoved)
        }
    }

    @Test func textShareCopiesBothFiles() throws {
        try withLink { _, folder in
            try Data("## Summary\n".utf8).write(to: folder.fileURL("notes.md"))
            let outgoing = try RepoFiles.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: outgoing) }
            let package = try MeetingShare.prepare(folder, format: .text, includeAudio: false, outgoing: outgoing,
                                                   protect: { _ in })
            #expect(package.files.map(\.lastPathComponent)
                    == [Self.name + MeetingShare.transcriptSuffix, Self.name + MeetingShare.notesSuffix])
        }
    }

    @Test func bundleRoundTripsWithoutAudio() throws {
        try withLink { _, folder in
            let dir = try RepoFiles.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent(MeetingBundle.fileName(for: folder))
            let contents = try MeetingBundle.export(folder, includeAudio: false, to: file)
            #expect(!contents.hasAudio)
            let destination = dir.appendingPathComponent("Imported")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            _ = try MeetingBundle.importBundle(at: file, into: MeetingsRoot(url: destination), context: nil)
            let imported = MeetingFolder(url: destination.appendingPathComponent(Self.name))
            for name in ["meeting.json", "transcript.json", "transcript.md"] {
                #expect(try Data(contentsOf: imported.fileURL(name)) == Data(contentsOf: folder.fileURL(name)))
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: imported.url.path).count == 3)
        }
    }

    @Test func stagingAndLedgerAreHiddenFromTheScan() throws {
        let root = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent(".link-" + LinkMeetingFixture.id)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: staging.appendingPathComponent("meeting.json"))
        try Data("{}".utf8).write(to: staging.appendingPathComponent("transcript.json"))
        try Data(#"{"links":[],"schema":1}"#.utf8).write(to: PhoneMeetingsLocation.linkLedger(root: root))
        let scan = try scan(root)
        #expect(scan.entries.isEmpty && scan.problems.isEmpty)
    }

    // MARK: Mac

    @Test func macImportPreviewSaysNoAudio() throws {
        try withLink { _, folder in
            let dir = try RepoFiles.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent(MeetingBundle.fileName(for: folder))
            try MeetingBundle.export(folder, includeAudio: false, to: file)
            let importer = MacBundleImporter(root: dir.appendingPathComponent("Meetings"), timeZone: LinkMeetingFixture.zone)
            guard case .success(let preview) = importer.preview(file) else {
                Issue.record("preview failed"); return
            }
            #expect(!preview.hasAudio && preview.hasTranscript)
            #expect(preview.title == "The roadmap, explained")
            #expect(preview.context == .business)
        }
    }

    @Test func macDetailHasTheSourceAndNoPlaybackFiles() throws {
        try withLink(under: "business") { root, folder in
            let entry = try entry(root)
            let key = MacMeetingsLocation.key(for: entry)
            let detail = try #require(MacMeetingDetail.load(key: key, root: root, timeZone: LinkMeetingFixture.zone))
            #expect(detail.sourceURL == "https://youtu.be/k3Jx9Qp2LmA")
            #expect(detail.playbackFiles.isEmpty)
            #expect(detail.transcript.hasTranscript && detail.canSummarize)
            #expect(detail.transcribeAgain == .notOffered)
            #expect(detail.title == "The roadmap, explained" && detail.context == .business)
            #expect(folder.linkSource() == detail.sourceURL)
        }
    }

    @Test func transcriptPageOfALinkShowsNoSpeakerName() throws {
        try withLink(under: "business") { root, folder in
            // the text the iPhone screen and the Mac detail both show (the wiring tests assert it)
            let page = TranscriptPage(document: try #require(try folder.readTranscript()), folderName: Self.name)
            #expect(page.plainText.hasPrefix("[00:00:00] Here is the roadmap.\n"))
            #expect(!page.plainText.contains("SPEAKER"))
            let detail = try #require(MacMeetingDetail.load(key: MacMeetingsLocation.key(for: try entry(root)),
                                                            root: root, timeZone: LinkMeetingFixture.zone))
            #expect(detail.transcript.displayText.contains("[00:00:00] Here is the roadmap."))
            #expect(!detail.transcript.displayText.contains("SPEAKER"))
        }
    }

    @Test func macRowOffersNoDeleteRecording() throws {
        try withLink(under: "business") { root, _ in
            let rows = MacLibraryRow.rows(from: try scan(root), section: .all)
            let row = try #require(rows.first)
            #expect(!row.hasAudio && row.hasTranscript)
            #expect(!row.offersDeleteRecording(transcriptionInFlight: false))
            #expect(!row.canTranscribeAgain)
        }
    }

    @Test func macTranscribeAgainIsNotOffered() throws {
        try withLink(under: "business") { root, _ in
            let scan = try scan(root)
            #expect(MacTranscribeAgain.state(of: scan.entries[0], origin: { .earlier }) == .notOffered)
            #expect(MacTranscribeAgainSurvey.make(from: scan).offered.isEmpty)
        }
    }

    @Test func macTranscriberDoesNotTakeIt() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let business = h.root.appendingPathComponent("business", isDirectory: true)
        let folder = try makeLink(in: business)
        #expect(MacTranscriptionRoute.choose(folder: folder, isInPerson: false, userName: nil) == .none)
        let record = try #require(try folder.readRecord())
        #expect(MacTranscriptionRoute.choose(folder: folder, record: record, userName: nil) == .none)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await h.settle(transcriber)
        #expect(h.transport.requests.isEmpty)
        #expect(h.statuses(of: folder).isEmpty)
        #expect(h.listing(folder) == ["meeting.json", "transcript.json", "transcript.md"])
    }

    @Test func macMoveMovesItAndRewritesContext() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let business = h.root.appendingPathComponent("business", isDirectory: true)
        let folder = try makeLink(in: business)
        let before = try #require(try folder.readRecord())
        let scan = try MeetingLibrary(layout: .standard(h.root), timeZone: LinkMeetingFixture.zone).scan()
        let key = MacMeetingsLocation.key(for: try #require(scan.entries.first))
        let transcriber = h.transcriber()
        let mover = h.macMover(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        let moved = try await mover.move(key: key, to: .context(.personal))
        let target = try #require(h.folder(moved.newKey))
        #expect(target.url.deletingLastPathComponent().lastPathComponent == "personal")
        let after = try #require(try target.readRecord())
        #expect(after.context == .personal && after.mode == .link)
        #expect(after.sourceURL == before.sourceURL)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(try Data(contentsOf: target.fileURL("transcript.json")) == Data(contentsOf: fixture("transcript.json")))
    }

    @Test func earlierMeetingsCountAndMoveIt() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(ContextLayoutIDs.business, work))
        let standard = h.root.appendingPathComponent("business", isDirectory: true)
        let folder = try makeLink(in: standard)
        let counts = try EarlierMeetings.counts(layout: layout, timeZone: MacTranscriberHarness.utc)
        #expect(counts[.business] == 1)
        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: MacTranscriberHarness.utc,
                                                home: URL(fileURLWithPath: "/nonexistent-home", isDirectory: true))
        let (mover, _, _) = earlierRig(h, layout: layout)
        let report = await mover.run(plan)
        #expect(report.movedCount == 1 && report.refused.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        let target = MeetingFolder(url: work.appendingPathComponent(Self.name))
        #expect(try target.readRecord()?.mode == .link)
        #expect(try target.readRecord()?.context == .business)
    }

    private func fixture(_ name: String) -> URL {
        LinkMeetingFixture.fixtureDirectory.appendingPathComponent(name)
    }
}
