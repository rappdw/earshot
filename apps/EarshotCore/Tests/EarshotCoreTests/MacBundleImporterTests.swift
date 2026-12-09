import Foundation
import Testing
import EarshotCore

struct MacBundleImporterTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private let folderName = BundleFixtures.folderName

    private struct Rig {
        let dir: URL
        let root: URL
        let importer: MacBundleImporter
        var bundle: URL { dir.appendingPathComponent("Downloads/weekly.earshotmeeting") }
    }

    private func withRig(_ body: (Rig) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Meetings", isDirectory: true)
        for name in ["business", "personal"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        try body(Rig(dir: dir, root: root, importer: MacBundleImporter(root: root, timeZone: Self.utc)))
    }

    /// Exports the standard fixture meeting (every file, audio included) to rig.bundle.
    private func makeBundle(_ rig: Rig, record: String? = nil, drop: [String] = [],
                            audioBytes: Int? = nil) throws {
        let source = try BundleFixtures.meeting(in: rig.dir.appendingPathComponent("src"), name: folderName)
        if let record { try Data(record.utf8).write(to: source.fileURL("meeting.json")) }
        for name in drop { try FileManager.default.removeItem(at: source.fileURL(name)) }
        if let audioBytes {
            for name in ["near_me.flac", "far_remote.flac"] where FileManager.default.fileExists(atPath: source.fileURL(name).path) {
                try Data(repeating: 0x2A, count: audioBytes).write(to: source.fileURL(name))
            }
        }
        try MeetingBundle.export(source, includeAudio: true, to: rig.bundle)
    }

    private func preview(_ rig: Rig) throws -> MacBundlePreview {
        try rig.importer.preview(rig.bundle).get()
    }

    private func failure<T>(_ result: Result<T, MacBundleImportFailure>) -> MacBundleImportFailure? {
        if case .failure(let error) = result { return error }
        return nil
    }

    private func snapshot(_ rig: Rig) throws -> [String: Data?] { try BundleFixtures.snapshot(rig.root) }

    // MARK: Preview

    @Test func previewShowsTitleDateAndContents() throws {
        try withRig { rig in
            try makeBundle(rig)
            let p = try preview(rig)
            #expect(p.fileName == "weekly.earshotmeeting")
            #expect(p.folderName == folderName)
            #expect(p.title == "Weekly sync")
            #expect(p.startedAt == Date(timeIntervalSince1970: 1_795_856_400))   // the folder name's 2026-11-28 09:00:00 UTC
            #expect(p.hasTranscript)
            #expect(p.hasNotes)
            #expect(p.hasAudio)
        }
    }

    @Test func previewUsesTheRecordsStartWhenItHasOne() throws {
        try withRig { rig in
            try makeBundle(rig, record: "{\"title\": \"Weekly sync\", \"started_at\": \"2026-11-28T10:30:00Z\"}\n")
            #expect(try preview(rig).startedAt == Date(timeIntervalSince1970: 1_795_861_800))
        }
    }

    @Test func previewReportsWhatIsMissing() throws {
        try withRig { rig in
            try makeBundle(rig, drop: ["transcript.json", "transcript.md", "notes.md", "near_me.flac", "far_remote.flac"])
            let p = try preview(rig)
            #expect(!p.hasTranscript)
            #expect(!p.hasNotes)
            #expect(!p.hasAudio)
        }
    }

    @Test func previewCountsEitherTranscriptFile() throws {
        try withRig { rig in
            try makeBundle(rig, drop: ["transcript.md"])
            #expect(try preview(rig).hasTranscript)
            try makeBundle(rig, drop: ["transcript.json"])
            #expect(try preview(rig).hasTranscript)
        }
    }

    @Test func previewFallsBackToFolderName() throws {
        try withRig { rig in
            for record in ["{\"mode\": \"remote\"}\n", "{\"title\": \"   \"}\n"] {
                try makeBundle(rig, record: record)
                #expect(try preview(rig).title == folderName)
            }
        }
    }

    @Test func previewWritesNothing() throws {
        try withRig { rig in
            try makeBundle(rig)
            let before = try snapshot(rig)
            _ = try preview(rig)
            #expect(try snapshot(rig) == before)
        }
    }

    // MARK: Import

    @Test func importIntoBusinessGivesContextKey() throws {
        try withRig { rig in
            try makeBundle(rig)
            let imported = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            #expect(imported.key == "business/" + folderName)
            #expect(imported.folderName == folderName)
            #expect(imported.renamedFrom == nil)
            let meeting = rig.root.appendingPathComponent("business/" + folderName)
            #expect(FileManager.default.fileExists(atPath: meeting.appendingPathComponent("meeting.json").path))
        }
    }

    @Test func importIntoPersonalGivesContextKey() throws {
        try withRig { rig in
            try makeBundle(rig)
            let imported = try rig.importer.importBundle(rig.bundle, to: .context(.personal), onCollision: .refuse).get()
            #expect(imported.key == "personal/" + folderName)
            #expect(FileManager.default.fileExists(atPath: rig.root.appendingPathComponent("personal/" + folderName).path))
        }
    }

    @Test func importIntoRootGivesBareKey() throws {
        try withRig { rig in
            try makeBundle(rig)
            let imported = try rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse).get()
            #expect(imported.key == folderName)
            #expect(FileManager.default.fileExists(atPath: rig.root.appendingPathComponent(folderName).path))
        }
    }

    @Test func importedMeetingIsListed() throws {
        try withRig { rig in
            try makeBundle(rig)
            let imported = try rig.importer.importBundle(rig.bundle, to: .context(.personal), onCollision: .refuse).get()
            let scan = try MeetingLibrary(roots: [MeetingsRoot(url: rig.root)], timeZone: Self.utc).scan()
            #expect(scan.entries.map { MacMeetingsLocation.key(for: $0) } == [imported.key])
        }
    }

    @Test func importLeavesTheBundleFile() throws {
        try withRig { rig in
            try makeBundle(rig)
            let before = try Data(contentsOf: rig.bundle)
            _ = try rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse).get()
            #expect(try Data(contentsOf: rig.bundle) == before)
        }
    }

    @Test func defaultDestinationFollowsSettings() {
        #expect(MacBundleImporter.defaultDestination(EarshotSettings(defaultContext: .business)) == .context(.business))
        #expect(MacBundleImporter.defaultDestination(EarshotSettings(defaultContext: .personal)) == .context(.personal))
        #expect(MacBundleImporter.defaultDestination(EarshotSettings(defaultContext: nil)) == .meetingsFolder)
    }

    @Test func importedIPhoneMeetingIsPendingNotAutoTranscribed() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let record = "{\"title\": \"Standup\", \"mode\": \"in-person\", \"profile\": \"ios\", "
            + "\"started_at\": \"2026-11-28T09:00:00Z\", \"ended_at\": \"2026-11-28T09:10:00Z\", \"duration_sec\": 600}\n"
        let source = try BundleFixtures.meeting(in: h.dir.appendingPathComponent("src"))
        try Data(record.utf8).write(to: source.fileURL("meeting.json"))
        for name in ["transcript.json", "transcript.md"] { try FileManager.default.removeItem(at: source.fileURL(name)) }
        try Data(repeating: 0x2A, count: 4096).write(to: source.fileURL("far_remote.flac"))
        try FileManager.default.removeItem(at: source.fileURL("near_me.flac"))
        let bundle = h.dir.appendingPathComponent("standup.earshotmeeting")
        try MeetingBundle.export(source, includeAudio: true, to: bundle)

        let importer = MacBundleImporter(root: h.root, timeZone: MacTranscriberHarness.utc)
        let imported = try importer.importBundle(bundle, to: .context(.business), onCollision: .refuse).get()
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: MacTranscriberHarness.utc).scan()
        let list = MacPendingList.make(from: scan, now: h.clock.now(), includeIgnored: false)
        #expect(list.rows.map(\.id) == [imported.key])
        #expect(list.rows.first?.modeText == "In person")

        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await h.settle(transcriber)
        #expect(h.transport.requests.isEmpty)
        #expect(h.items.isEmpty)
    }

    // MARK: Collisions

    @Test func collisionInSameContextIsRefused() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            let result = rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            #expect(failure(result) == .collision(existingName: folderName))
        }
    }

    @Test func collisionInAnotherContextIsRefused() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            for destination in [RecordingDestination.context(.personal), .meetingsFolder] {
                let result = rig.importer.importBundle(rig.bundle, to: destination, onCollision: .refuse)
                #expect(failure(result) == .collision(existingName: folderName))
            }
        }
    }

    @Test func collisionWritesNothing() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            let before = try snapshot(rig)
            _ = rig.importer.importBundle(rig.bundle, to: .context(.personal), onCollision: .refuse)
            #expect(try snapshot(rig) == before)
            let names = try BundleAssertions.fileNames(rig.root.appendingPathComponent("personal"))
            #expect(names.isEmpty)
        }
    }

    @Test func importAsCopyTakesNextName() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            let copy = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .keepBoth).get()
            #expect(copy.key.hasSuffix("_weekly-sync-2"))
            #expect(copy.key.hasPrefix("business/"))
            #expect(copy.renamedFrom == folderName)
            let third = try rig.importer.importBundle(rig.bundle, to: .context(.personal), onCollision: .keepBoth).get()
            #expect(third.key.hasSuffix("_weekly-sync-3"))
        }
    }

    @Test func collisionMessageNamesTheFolder() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse).get()
            let error = try #require(failure(rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse)))
            #expect(error.message == "A meeting named " + folderName + " is already in the library.")
        }
    }

    @Test func onlyCollisionOffersCopy() {
        #expect(MacBundleImportFailure.collision(existingName: "x").offersCopy)
        #expect(!MacBundleImportFailure.notABundleFile.offersCopy)
        #expect(!MacBundleImportFailure.unreadable.offersCopy)
        #expect(!MacBundleImportFailure.invalid(.missingRecord).offersCopy)
        #expect(!MacBundleImportFailure.couldNotWrite.offersCopy)
    }

    // MARK: Invalid bundles

    @Test func damagedBundleIsInvalidAndWritesNothing() throws {
        try withRig { rig in
            try makeBundle(rig)
            var bytes = try Data(contentsOf: rig.bundle)
            let marker = try #require(bytes.range(of: Data("Alex: hello".utf8)))
            bytes[marker.lowerBound] ^= 0xFF
            try bytes.write(to: rig.bundle)
            let before = try snapshot(rig)
            let expected = MacBundleImportFailure.invalid(.crcMismatch(.transcriptMarkdown))
            #expect(failure(rig.importer.preview(rig.bundle)) == expected)
            #expect(failure(rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)) == expected)
            #expect(try snapshot(rig) == before)
        }
    }

    @Test func notAZipIsInvalid() throws {
        try withRig { rig in
            try Data("this is only text, not a zip archive at all".utf8).write(to: rig.bundle)
            let before = try snapshot(rig)
            for result in [failure(rig.importer.preview(rig.bundle)),
                           failure(rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse))] {
                guard case .invalid(.notABundle)? = result else {
                    Issue.record("expected invalid(notABundle)")
                    continue
                }
            }
            #expect(try snapshot(rig) == before)
        }
    }

    @Test func wrongExtensionIsRefusedUnread() throws {
        try withRig { rig in
            try makeBundle(rig)
            let renamed = rig.dir.appendingPathComponent("Downloads/weekly.zip")
            try FileManager.default.moveItem(at: rig.bundle, to: renamed)
            #expect(failure(rig.importer.preview(renamed)) == .notABundleFile)
            #expect(failure(rig.importer.importBundle(renamed, to: .meetingsFolder, onCollision: .refuse)) == .notABundleFile)
            let web = try #require(URL(string: "https://earmark.example.invalid/weekly.earshotmeeting"))
            #expect(failure(rig.importer.preview(web)) == .notABundleFile)
            #expect(!MacBundleImporter.isBundleFile(web))
            #expect(!MacBundleImporter.isBundleFile(renamed))
            #expect(MacBundleImporter.isBundleFile(URL(fileURLWithPath: "/tmp/A.EarshotMeeting")))
            #expect(try BundleAssertions.fileNames(rig.root) == ["business", "personal"])
        }
    }

    @Test func missingFileIsUnreadable() throws {
        try withRig { rig in
            #expect(failure(rig.importer.preview(rig.bundle)) == .unreadable)
            #expect(failure(rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse)) == .unreadable)
            try FileManager.default.createDirectory(at: rig.bundle, withIntermediateDirectories: true)
            #expect(failure(rig.importer.preview(rig.bundle)) == .unreadable)
        }
    }

    @Test func invalidMessageWrapsDescription() {
        let error = MeetingBundleError.missingRecord
        #expect(MacBundleImportFailure.invalid(error).message
                == "SoundMargin could not import this file: " + error.description + ". Nothing was added to the library.")
    }

    @Test func messagesForEveryCase() {
        #expect(MacBundleImportFailure.notABundleFile.message
                == "This is not a SoundMargin meeting file. Only .earshotmeeting files can be imported.")
        #expect(MacBundleImportFailure.unreadable.message == "SoundMargin could not read this file.")
        #expect(MacBundleImportFailure.collision(existingName: "n").message == "A meeting named n is already in the library.")
        #expect(MacBundleImportFailure.couldNotWrite.message
                == "SoundMargin could not add the meeting to the meetings folder. Nothing was added to the library.")
        let all = [MacBundleImportFailure.notABundleFile, .unreadable, .invalid(.unsafePath),
                   .collision(existingName: "n"), .couldNotWrite]
        #expect(!all.contains { $0.message.contains("\u{2014}") })
    }

    @Test func unwritableDestinationIsCouldNotWrite() throws {
        try withRig { rig in
            try makeBundle(rig)
            // The business folder is a file, so nothing can be created in it.
            try FileManager.default.removeItem(at: rig.root.appendingPathComponent("business"))
            try Data("not a folder".utf8).write(to: rig.root.appendingPathComponent("business"))
            let result = rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            #expect(failure(result) == .couldNotWrite)
            #expect(try BundleAssertions.fileNames(rig.root) == ["business", "personal"])
        }
    }

    @Test func stagingFoldersAreNamedAsDesigned() {
        #expect(MeetingBundle.importStagingPrefix == ".import-")
    }

    // MARK: Leftovers

    @Test func sweepRemovesImportLeftoversInAllThreeLocations() throws {
        try withRig { rig in
            let fm = FileManager.default
            let leftovers = [rig.root, rig.root.appendingPathComponent("business"), rig.root.appendingPathComponent("personal")]
                .map { $0.appendingPathComponent(MeetingBundle.importStagingPrefix + UUID().uuidString, isDirectory: true) }
            for url in leftovers {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                try Data("x".utf8).write(to: url.appendingPathComponent("meeting.json"))
            }
            MacBundleImporter.sweepImportLeftovers(in: rig.root)
            for url in leftovers { #expect(!fm.fileExists(atPath: url.path)) }
        }
    }

    @Test func sweepLeavesOtherHiddenFolders() throws {
        try withRig { rig in
            let fm = FileManager.default
            var kept: [URL] = []
            for parent in [rig.root, rig.root.appendingPathComponent("business")] {
                for name in [".deleting-x", ".earshot-incoming-x", "import-visible", folderName] {
                    let url = parent.appendingPathComponent(name, isDirectory: true)
                    try fm.createDirectory(at: url, withIntermediateDirectories: true)
                    kept.append(url)
                }
            }
            let file = rig.root.appendingPathComponent(".import-file")
            try Data("x".utf8).write(to: file)
            let nested = rig.root.appendingPathComponent("business/\(folderName)/.import-inner", isDirectory: true)
            try fm.createDirectory(at: nested, withIntermediateDirectories: true)
            MacBundleImporter.sweepImportLeftovers(in: rig.root)
            for url in kept + [file, nested] { #expect(fm.fileExists(atPath: url.path)) }
        }
    }

    @Test func importSweepsFirst() throws {
        try withRig { rig in
            try makeBundle(rig)
            let leftover = rig.root.appendingPathComponent("business/" + MeetingBundle.importStagingPrefix + "CRASHED", isDirectory: true)
            try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
            _ = try rig.importer.importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            #expect(!FileManager.default.fileExists(atPath: leftover.path))
            #expect(try BundleAssertions.fileNames(rig.root.appendingPathComponent("business")) == [folderName])
        }
    }

    @Test func refusedImportStillSweepsLeftovers() throws {
        try withRig { rig in
            try makeBundle(rig)
            _ = try rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse).get()
            let leftover = rig.root.appendingPathComponent("personal/" + MeetingBundle.importStagingPrefix + "CRASHED", isDirectory: true)
            try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
            #expect(failure(rig.importer.importBundle(rig.bundle, to: .meetingsFolder, onCollision: .refuse)) != nil)
            #expect(!FileManager.default.fileExists(atPath: leftover.path))
        }
    }
}
