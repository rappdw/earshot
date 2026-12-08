import Foundation
import Testing
import EarshotCore

struct MacBundleImporterLayoutTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private let folderName = BundleFixtures.folderName
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    private struct Rig {
        let dir: URL
        let root: URL
        let work: URL
        let drive: URL
        let archive: URL
        var bundle: URL { dir.appendingPathComponent("Downloads/weekly.earshotmeeting") }

        func layout(business: ChosenFolder? = nil, earlier: [ChosenFolder] = [], personal: ChosenFolder? = nil) -> MeetingsLayout {
            MeetingsLayout(meetingsFolder: root, contexts: [
                ContextFolders(context: .business, current: business.map { .chosen($0) } ?? .standard, earlier: earlier),
                ContextFolders(context: .personal, current: personal.map { .chosen($0) } ?? .standard)])
        }
        func chosen(_ id: String, _ url: URL?) -> ChosenFolder { ChosenFolder(id: id, url: url, displayPath: "~/x") }
    }

    private func withRig(_ body: (Rig) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Meetings", isDirectory: true)
        for name in ["business", "personal"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        var made: [URL] = []
        for name in ["Work", "Drive", "Archive", "Downloads"] {
            let url = dir.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            made.append(url)
        }
        let source = try BundleFixtures.meeting(in: dir.appendingPathComponent("src"), name: folderName)
        try MeetingBundle.export(source, includeAudio: true,
                                 to: dir.appendingPathComponent("Downloads/weekly.earshotmeeting"))
        try body(Rig(dir: dir, root: root, work: made[0], drive: made[1], archive: made[2]))
    }

    private func importer(_ rig: Rig, _ layout: MeetingsLayout) -> MacBundleImporter {
        MacBundleImporter(layout: layout, timeZone: Self.utc)
    }

    private func names(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    @Test func importsIntoTheChosenCurrentFolder() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work))
            let result = importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            let imported = try result.get()
            #expect(imported.folderName == folderName)
            #expect(names(rig.work) == [folderName])
            #expect(names(rig.root.appendingPathComponent("business")).isEmpty)
            let folder = MeetingFolder(url: rig.work.appendingPathComponent(folderName, isDirectory: true))
            #expect(try folder.readRecord()?.title == "Weekly sync")
            // The meetings folder and the other context are unaffected.
            let top = importer(rig, layout).importBundle(rig.bundle, to: .meetingsFolder, onCollision: .keepBoth)
            #expect(try top.get().key == folderName + "-2")
        }
    }

    @Test func keyNamesTheChosenLocation() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work), personal: rig.chosen(personalID, rig.drive))
            let business = try importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .refuse).get()
            #expect(business.key == "business@\(businessID)/\(folderName)")
            #expect(MacMeetingsLocation.folder(key: business.key, in: layout)?.name == folderName)
            let personal = try importer(rig, layout).importBundle(rig.bundle, to: .context(.personal), onCollision: .keepBoth).get()
            #expect(personal.key == "personal@\(personalID)/\(personal.folderName)")
            #expect(personal.renamedFrom == folderName)
            #expect(names(rig.drive) == [personal.folderName])
            // The standard layout keeps the old keys.
            let standard = try importer(rig, .standard(rig.root)).importBundle(rig.bundle, to: .context(.business), onCollision: .keepBoth).get()
            #expect(standard.key == "business/\(standard.folderName)")
        }
    }

    @Test func collisionInAnEarlierFolderIsReported() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work),
                                    earlier: [rig.chosen(ContextLayoutIDs.other, rig.archive)])
            try BundleFixtures.meeting(in: rig.archive, name: folderName)
            let result = importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            guard case .failure(.collision(let existing)) = result else { Issue.record("expected a collision"); return }
            #expect(existing == folderName)
            #expect(names(rig.work).isEmpty)
        }
    }

    @Test func collisionInAChosenCurrentIsReported() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work), personal: rig.chosen(personalID, rig.drive))
            try BundleFixtures.meeting(in: rig.work, name: folderName)
            // Whichever destination the bundle goes to, a same-named meeting anywhere is a collision.
            for destination in [RecordingDestination.context(.business), .context(.personal), .meetingsFolder] {
                let result = importer(rig, layout).importBundle(rig.bundle, to: destination, onCollision: .refuse)
                #expect(result.failureValue == .collision(existingName: folderName))
            }
            #expect(names(rig.drive).isEmpty)
        }
    }

    @Test func importAsCopySkipsNamesInEveryFolder() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work),
                                    earlier: [rig.chosen(ContextLayoutIDs.other, rig.archive)])
            try BundleFixtures.meeting(in: rig.archive, name: folderName)
            try BundleFixtures.meeting(in: rig.root.appendingPathComponent("personal"), name: folderName + "-2")
            try BundleFixtures.meeting(in: rig.root, name: folderName + "-3")
            let imported = try importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .keepBoth).get()
            #expect(imported.folderName == folderName + "-4")
            #expect(imported.renamedFrom == folderName)
            #expect(names(rig.work) == [folderName + "-4"])
        }
    }

    @Test func unavailableDestinationFails() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, nil))
            let before = try BundleFixtures.snapshot(rig.dir)
            let result = importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            #expect(result.failureValue == .folderUnavailable(.business))
            #expect(result.failureValue?.offersCopy == false)
            #expect(try BundleFixtures.snapshot(rig.dir) == before)
            // The other context still imports.
            #expect(throws: Never.self) {
                try importer(rig, layout).importBundle(rig.bundle, to: .context(.personal), onCollision: .refuse).get()
            }
        }
    }

    @Test func aChosenFolderThatIsGoneIsNotCreated() throws {
        try withRig { rig in
            let gone = rig.dir.appendingPathComponent("Unplugged/Meetings", isDirectory: true)
            let layout = rig.layout(business: rig.chosen(businessID, gone))
            let result = importer(rig, layout).importBundle(rig.bundle, to: .context(.business), onCollision: .refuse)
            #expect(result.failureValue == .folderUnavailable(.business))
            #expect(!FileManager.default.fileExists(atPath: rig.dir.appendingPathComponent("Unplugged").path))
        }
    }

    @Test func aStandardFolderIsStillCreated() throws {
        try withRig { rig in
            try FileManager.default.removeItem(at: rig.root.appendingPathComponent("personal"))
            let result = importer(rig, rig.layout()).importBundle(rig.bundle, to: .context(.personal), onCollision: .refuse)
            #expect(try result.get().key == "personal/\(folderName)")
            #expect(names(rig.root.appendingPathComponent("personal")) == [folderName])
        }
    }

    @Test func leftoversSweptInChosenFolders() throws {
        try withRig { rig in
            let layout = rig.layout(business: rig.chosen(businessID, rig.work),
                                    earlier: [rig.chosen(ContextLayoutIDs.other, rig.archive)])
            let leftover = MeetingBundle.importStagingPrefix + "abc"
            let places = [rig.root, rig.root.appendingPathComponent("business"), rig.work, rig.archive]
            for place in places {
                try FileManager.default.createDirectory(at: place.appendingPathComponent(leftover), withIntermediateDirectories: true)
                // A file with the prefix, and a meeting, are not touched.
                try Data("x".utf8).write(to: place.appendingPathComponent(leftover + "-file"))
            }
            try BundleFixtures.meeting(in: rig.work, name: "2026-11-01_100000_keep")
            MacBundleImporter.sweepImportLeftovers(in: layout)
            for place in places {
                #expect(!FileManager.default.fileExists(atPath: place.appendingPathComponent(leftover).path))
                #expect(FileManager.default.fileExists(atPath: place.appendingPathComponent(leftover + "-file").path))
            }
            #expect(names(rig.work).contains("2026-11-01_100000_keep"))
            // An import sweeps them too.
            for place in places {
                try FileManager.default.createDirectory(at: place.appendingPathComponent(leftover), withIntermediateDirectories: true)
            }
            _ = try importer(rig, layout).importBundle(rig.bundle, to: .meetingsFolder, onCollision: .keepBoth).get()
            for place in places {
                #expect(!FileManager.default.fileExists(atPath: place.appendingPathComponent(leftover).path))
            }
        }
    }

    @Test func theCreateParentFormRefusesAMissingParent() throws {
        try withRig { rig in
            let source = try FileByteSource(url: rig.bundle)
            let missing = rig.dir.appendingPathComponent("Missing", isDirectory: true)
            #expect(throws: (any Error).self) {
                try MeetingBundle.importBundle(source, into: missing, createParent: false,
                                               collisionFolders: [rig.root], onCollision: .refuse)
            }
            #expect(!FileManager.default.fileExists(atPath: missing.path))
            let made = try MeetingBundle.importBundle(source, into: missing, createParent: true,
                                                      collisionFolders: [rig.root], onCollision: .refuse)
            #expect(made.folder.name == folderName)
        }
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
