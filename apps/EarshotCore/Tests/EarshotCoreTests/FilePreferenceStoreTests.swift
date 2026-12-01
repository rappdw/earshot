import Foundation
import Testing
@testable import EarshotCore

struct FilePreferenceStoreTests {
    private struct Fixture {
        let folder: URL
        let file: URL
        let sink = MemoryLogSink()
        var logger: AppLogger { AppLogger(category: "test", sink: sink) }

        init() throws {
            folder = try RepoFiles.temporaryDirectory()
            file = folder.appendingPathComponent(FilePreferenceStore.fileName)
        }

        func store() -> FilePreferenceStore { FilePreferenceStore(fileURL: file, logger: logger) }
        func cleanUp() { try? FileManager.default.removeItem(at: folder) }
        var bytes: Data? { try? Data(contentsOf: file) }
        var names: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }
    }

    private static let server = "https://earmark.example.invalid"

    @Test func fileFormatIsExact() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set(Self.server, forKey: "earshot.server-url")
        store.set(Data("{}".utf8), forKey: "earshot.settings")
        let expected = #"{"schema":1,"values":{"earshot.server-url":{"string":"https://earmark.example.invalid"},"earshot.settings":{"data":"e30="}}}"#
        #expect(f.bytes == Data(expected.utf8))
    }

    @Test func roundTripsStringAndData() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let first = f.store()
        first.set(Self.server, forKey: "a")
        first.set(Data([0, 1, 2, 255]), forKey: "b")
        let second = f.store()
        #expect(second.string(forKey: "a") == Self.server)
        #expect(second.data(forKey: "b") == Data([0, 1, 2, 255]))
        #expect(second.keys == ["a", "b"])
        #expect(second.value(forKey: "a") == .string(Self.server))
    }

    @Test func typesAreStrict() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("text", forKey: "s")
        store.set(Data("x".utf8), forKey: "d")
        #expect(store.data(forKey: "s") == nil)
        #expect(store.string(forKey: "d") == nil)
        #expect(store.string(forKey: "s") == "text")
        #expect(store.data(forKey: "d") == Data("x".utf8))
    }

    @Test func setNilRemoves() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("text", forKey: "s")
        store.set(nil, forKey: "s")
        #expect(store.string(forKey: "s") == nil)
        #expect(f.store().string(forKey: "s") == nil)
    }

    @Test func removeObjectRewritesFile() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("1", forKey: "a")
        store.set("2", forKey: "b")
        store.removeObject(forKey: "a")
        let expected = #"{"schema":1,"values":{"b":{"string":"2"}}}"#
        #expect(f.bytes == Data(expected.utf8))
    }

    @Test func removingAnAbsentKeyWritesNothing() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.removeObject(forKey: "nothing")
        #expect(f.bytes == nil)
    }

    @Test func unsupportedTypeIsNotStored() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set(42, forKey: "n")
        #expect(store.value(forKey: "n") == nil)
        #expect(f.bytes == nil)
        #expect(f.sink.entries.map(\.message) == ["preference value of an unsupported type was not stored"])
    }

    @Test func settingSameValueWritesNothing() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("one", forKey: "k")
        let replacement = Data("replaced".utf8)
        try replacement.write(to: f.file)
        store.set("one", forKey: "k")
        #expect(f.bytes == replacement)
        store.set("two", forKey: "k")
        #expect(f.bytes != replacement)
    }

    @Test func missingFileReadsEmpty() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        #expect(store.isAvailable)
        #expect(store.keys.isEmpty)
        #expect(store.string(forKey: "k") == nil)
        #expect(f.bytes == nil)
    }

    @Test func corruptFileReadsEmptyThenIsReplaced() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try Data("not json at all".utf8).write(to: f.file)
        let store = f.store()
        #expect(store.isAvailable)
        #expect(store.keys.isEmpty)
        #expect(f.sink.entries.map(\.message).contains("preferences file is not valid; starting empty"))
        store.set("v", forKey: "k")
        #expect(f.store().string(forKey: "k") == "v")
    }

    @Test func fileWithoutValuesObjectReadsEmpty() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try Data(#"{"schema":1,"values":[1,2]}"#.utf8).write(to: f.file)
        let store = f.store()
        #expect(store.isAvailable)
        #expect(store.keys.isEmpty)
    }

    @Test func badEntriesAreSkippedOneByOne() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let text = #"{"schema":1,"values":{"bad64":{"data":"!!!"},"num":{"string":5},"two":{"string":"a","data":"e30="},"good":{"string":"kept"},"none":{},"flat":"x"}}"#
        try Data(text.utf8).write(to: f.file)
        let store = f.store()
        #expect(store.isAvailable)
        #expect(store.keys == ["good"])
        #expect(store.string(forKey: "good") == "kept")
    }

    @Test func unreadableFileIsNeverOverwritten() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try FileManager.default.createDirectory(at: f.file, withIntermediateDirectories: false)
        let store = f.store()
        #expect(!store.isAvailable)
        #expect(store.string(forKey: "k") == nil)
        #expect(store.keys.isEmpty)
        store.set("v", forKey: "k")
        store.removeObject(forKey: "k")
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: f.file.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(throws: FilePreferenceStoreError.unavailable) {
            try store.addMissing(["k": .string("v")])
        }

        try FileManager.default.removeItem(at: f.file)
        let text = #"{"schema":1,"values":{"k":{"string":"late"}}}"#
        try Data(text.utf8).write(to: f.file)
        #expect(store.isAvailable)
        #expect(store.string(forKey: "k") == "late")
    }

    @Test func writesLeaveOnlyTheFile() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        for index in 0..<5 { store.set("v\(index)", forKey: "k\(index)") }
        store.removeObject(forKey: "k0")
        #expect(f.names == [FilePreferenceStore.fileName])
    }

    @Test func leftoverTemporaryFilesAreRemoved() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let stale = f.folder.appendingPathComponent(".preferences.json.tmp-\(UUID().uuidString)")
        let other = f.folder.appendingPathComponent("other.txt")
        try Data("secret words".utf8).write(to: stale)
        try Data("keep".utf8).write(to: other)
        _ = f.store()
        #expect(f.names == ["other.txt"])
    }

    @Test func writeFailureKeepsOldValues() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("old", forKey: "k")
        try FileManager.default.removeItem(at: f.folder)
        store.set("new", forKey: "k")
        #expect(store.string(forKey: "k") == "old")
        #expect(f.sink.entries.map(\.message).contains("preferences could not be saved"))
    }

    @Test func addMissingAddsOnlyNewKeysInOneSortedBatch() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("mine", forKey: "b")
        let added = try store.addMissing(["c": .string("3"), "b": .string("theirs"), "a": .data(Data("1".utf8))])
        #expect(added == ["a", "c"])
        #expect(store.string(forKey: "b") == "mine")
        let none = try store.addMissing(["b": .string("again")])
        #expect(none.isEmpty)
    }

    @Test func addMissingWritesNothingWhenNothingIsNew() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("mine", forKey: "b")
        let replacement = Data("replaced".utf8)
        try replacement.write(to: f.file)
        let none = try store.addMissing(["b": .string("theirs")])
        #expect(none.isEmpty)
        #expect(f.bytes == replacement)
    }

    @Test func addMissingWriteFailureLeavesCacheUnchanged() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        store.set("old", forKey: "k")
        try FileManager.default.removeItem(at: f.folder)
        #expect(throws: (any Error).self) {
            try store.addMissing(["z": .string("1")])
        }
        #expect(store.value(forKey: "z") == nil)
    }

    @Test func concurrentUseIsSafe() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let store = f.store()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<100 {
                group.addTask { store.set("v\(index)", forKey: "k\(index)") }
            }
        }
        let fresh = f.store()
        #expect(fresh.keys.count == 100)
        for index in 0..<100 { #expect(fresh.string(forKey: "k\(index)") == "v\(index)") }
    }

    @Test func locationIsUnderApplicationSupportSettings() {
        let support = URL(fileURLWithPath: "/x/Application Support")
        #expect(PhonePreferencesLocation.folder(applicationSupport: support).path == "/x/Application Support/Settings")
        #expect(PhonePreferencesLocation.file(applicationSupport: support).path
                == "/x/Application Support/Settings/preferences.json")
    }
}
