import Foundation
import Testing
@testable import EarshotCore

struct PreferenceMigrationTests {
    private static let server = "https://earmark.example.invalid"
    private static let settings = Data(#"{"name":"Alex","glossary":["Quillfeather"]}"#.utf8)
    private static let bookmark = Data([9, 8, 7])

    private struct World {
        let folder: URL
        let file: URL
        let sink = MemoryLogSink()
        var logger: AppLogger { AppLogger(category: "test", sink: sink) }

        init(createFolder: Bool = true) throws {
            folder = try RepoFiles.temporaryDirectory()
            file = folder.appendingPathComponent(FilePreferenceStore.fileName, isDirectory: false)
            if !createFolder { try FileManager.default.removeItem(at: folder) }
        }

        func store() -> FilePreferenceStore { FilePreferenceStore(fileURL: file, logger: logger) }
        func cleanUp() { try? FileManager.default.removeItem(at: folder) }
        var bytes: Data? { try? Data(contentsOf: file) }
        var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

        func run(_ legacy: any PreferenceStore, into store: FilePreferenceStore? = nil) -> PreferenceMigrationReport {
            PreferenceMigration.run(from: legacy, into: store ?? self.store(),
                                    keys: PreferenceKey.all, logger: logger)
        }
    }

    private static func fullLegacy() -> MemoryPreferences {
        let legacy = MemoryPreferences()
        legacy.set(server, forKey: PreferenceKey.serverURL)
        legacy.set(settings, forKey: PreferenceKey.settings)
        legacy.set(bookmark, forKey: PreferenceKey.meetingsFolderBookmark)
        return legacy
    }

    private static func legacy(copying values: [String: Any]) -> MemoryPreferences {
        let legacy = MemoryPreferences()
        for (key, value) in values { legacy.set(value, forKey: key) }
        return legacy
    }

    @Test func movesEveryKeyAndClearsLegacy() throws {
        let w = try World()
        defer { w.cleanUp() }
        let legacy = Self.fullLegacy()
        let report = w.run(legacy)
        #expect(report.outcome == .moved)
        #expect(report.copied == PreferenceKey.all)
        #expect(report.removed == PreferenceKey.all)
        let fresh = w.store()
        #expect(fresh.string(forKey: PreferenceKey.serverURL) == Self.server)
        #expect(fresh.data(forKey: PreferenceKey.settings) == Self.settings)
        #expect(fresh.data(forKey: PreferenceKey.meetingsFolderBookmark) == Self.bookmark)
        #expect(legacy.values.isEmpty)
    }

    /// The protocol reads only String and Data, so a value of another type is
    /// not "read" and is left alone (earshot never wrote one).
    @Test func valueOfAnotherTypeIsNeitherCopiedNorRemoved() throws {
        let w = try World()
        defer { w.cleanUp() }
        let alone = MemoryPreferences()
        alone.set(7, forKey: PreferenceKey.settings)
        let report = w.run(alone)
        #expect(report.outcome == .nothingToMove)
        #expect(alone.values.count == 1)
        #expect(w.bytes == nil)

        let mixed = MemoryPreferences()
        mixed.set(Self.server, forKey: PreferenceKey.serverURL)
        mixed.set(7, forKey: PreferenceKey.settings)
        let second = w.run(mixed)
        #expect(second.outcome == .moved)
        #expect(second.copied == [PreferenceKey.serverURL])
        #expect(second.removed == [PreferenceKey.serverURL])
        #expect(mixed.values.count == 1)
        #expect(w.store().keys == [PreferenceKey.serverURL])
    }

    @Test func legacyThatReadsEmptyIsNeverRemovedFrom() throws {
        let w = try World()
        defer { w.cleanUp() }
        let legacy = UnreadableLegacyPreferences()
        let report = w.run(legacy)
        #expect(report.outcome == .nothingToMove)
        #expect(legacy.removals.isEmpty)
        #expect(w.names.isEmpty)
    }

    @Test func removalsHappenOnlyAfterTheFileHoldsTheValue() throws {
        let w = try World()
        defer { w.cleanUp() }
        let legacy = LossyRemovalPreferences(values: Self.fullLegacy().values, keepRemovals: 99)
        let file = w.file
        let sink = w.sink
        var seen: [String: Bool] = [:]
        legacy.onRemove = { key in
            let reader = FilePreferenceStore(fileURL: file, logger: AppLogger(category: "t", sink: sink))
            seen[key] = reader.value(forKey: key) != nil
        }
        let report = w.run(legacy)
        #expect(report.outcome == .moved)
        #expect(seen.count == PreferenceKey.all.count)
        for key in PreferenceKey.all { #expect(seen[key] == true) }
    }

    @Test func killBeforeFileWriteFinishesNextRun() throws {
        let w = try World(createFolder: false)
        defer { w.cleanUp() }
        let legacy = Self.fullLegacy()
        let first = w.run(legacy)
        #expect(first.outcome == .writeFailed)
        #expect(legacy.values.count == 3)

        try FileManager.default.createDirectory(at: w.folder, withIntermediateDirectories: true)
        let stale = w.folder.appendingPathComponent(".preferences.json.tmp-\(UUID().uuidString)")
        try Data("leftover".utf8).write(to: stale)
        let second = w.run(legacy)
        #expect(second.outcome == .moved)
        #expect(second.copied == PreferenceKey.all)
        #expect(legacy.values.isEmpty)
        #expect(w.names == [FilePreferenceStore.fileName])
    }

    @Test func killAfterFileWriteFinishesNextRun() throws {
        let w = try World()
        defer { w.cleanUp() }
        let lossy = LossyRemovalPreferences(values: Self.fullLegacy().values, keepRemovals: 0)
        let first = w.run(lossy)
        #expect(first.outcome == .moved)
        #expect(lossy.values.count == 3)
        let written = try #require(w.bytes)

        let left = Self.legacy(copying: lossy.values)
        let second = w.run(left)
        #expect(second.outcome == .moved)
        #expect(second.copied.isEmpty)
        #expect(second.removed == PreferenceKey.all)
        #expect(left.values.isEmpty)
        #expect(w.bytes == written)
    }

    @Test func killAfterSomeRemovalsFinishesNextRun() throws {
        let w = try World()
        defer { w.cleanUp() }
        let lossy = LossyRemovalPreferences(values: Self.fullLegacy().values, keepRemovals: 1)
        _ = w.run(lossy)
        #expect(lossy.values.count == 2)
        let written = try #require(w.bytes)

        let left = Self.legacy(copying: lossy.values)
        let second = w.run(left)
        #expect(second.outcome == .moved)
        #expect(second.copied.isEmpty)
        #expect(second.removed.count == 2)
        #expect(left.values.isEmpty)
        #expect(w.bytes == written)
    }

    @Test func killAfterAllRemovalsIsNothingToMove() throws {
        let w = try World()
        defer { w.cleanUp() }
        _ = w.run(Self.fullLegacy())
        let written = try #require(w.bytes)
        let second = w.run(MemoryPreferences())
        #expect(second.outcome == .nothingToMove)
        #expect(second.copied.isEmpty)
        #expect(second.removed.isEmpty)
        #expect(w.bytes == written)
    }

    @Test func fileValueWinsOverLegacy() throws {
        let w = try World()
        defer { w.cleanUp() }
        let store = w.store()
        store.set("https://b.earmark.example.invalid", forKey: PreferenceKey.serverURL)
        let legacy = MemoryPreferences()
        legacy.set(Self.server, forKey: PreferenceKey.serverURL)
        legacy.set(Self.settings, forKey: PreferenceKey.settings)
        let report = w.run(legacy, into: store)
        #expect(report.outcome == .moved)
        #expect(report.copied == [PreferenceKey.settings])
        #expect(report.removed == [PreferenceKey.serverURL, PreferenceKey.settings])
        #expect(store.string(forKey: PreferenceKey.serverURL) == "https://b.earmark.example.invalid")
        #expect(legacy.values.isEmpty)
    }

    @Test func unavailableStoreLeavesLegacyUntouched() throws {
        let w = try World()
        defer { w.cleanUp() }
        try FileManager.default.createDirectory(at: w.file, withIntermediateDirectories: false)
        let legacy = Self.fullLegacy()
        let report = w.run(legacy)
        #expect(report.outcome == .storeUnavailable)
        #expect(report.copied.isEmpty)
        #expect(report.removed.isEmpty)
        #expect(legacy.values.count == 3)
    }

    @Test func unavailableStoreWithNothingFoundRemovesNothing() throws {
        let w = try World()
        defer { w.cleanUp() }
        try FileManager.default.createDirectory(at: w.file, withIntermediateDirectories: false)
        let legacy = MemoryPreferences()
        legacy.set(7, forKey: PreferenceKey.settings)
        let report = w.run(legacy)
        #expect(report.outcome == .storeUnavailable)
        #expect(legacy.values.count == 1)
    }

    @Test func writeFailureLeavesLegacyUntouched() throws {
        let w = try World(createFolder: false)
        defer { w.cleanUp() }
        let legacy = Self.fullLegacy()
        let report = w.run(legacy)
        #expect(report.outcome == .writeFailed)
        #expect(report.copied.isEmpty)
        #expect(report.removed.isEmpty)
        #expect(legacy.values.count == 3)
    }

    @Test func nothingToMoveWritesNoFile() throws {
        let w = try World()
        defer { w.cleanUp() }
        let report = w.run(MemoryPreferences())
        #expect(report.outcome == .nothingToMove)
        #expect(w.names.isEmpty)
    }

    @Test func otherKeysAreNotTouched() throws {
        let w = try World()
        defer { w.cleanUp() }
        let legacy = Self.fullLegacy()
        legacy.set("keep", forKey: "other.key")
        _ = w.run(legacy)
        #expect(legacy.string(forKey: "other.key") == "keep")
        #expect(legacy.values.count == 1)
        #expect(w.store().string(forKey: "other.key") == nil)
    }

    @Test func logsCountsOnly() throws {
        let w = try World()
        defer { w.cleanUp() }
        _ = w.run(Self.fullLegacy())
        let text = w.sink.entries.map(\.message)
        #expect(text == ["preferences moved out of defaults: 3 copied, 3 removed"])
        for line in text {
            #expect(!line.contains("invalid"))
            #expect(!line.contains("Quillfeather"))
            #expect(!line.contains("Alex"))
        }
    }
}
