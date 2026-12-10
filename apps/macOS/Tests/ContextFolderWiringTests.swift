import Foundation
import Observation
import Testing
@testable import EarshotMac

/// Context folders through the app's own types, over real files, plain-path
/// bookmarks and the stub transport: nothing leaves the process. Security-scoped
/// bookmarks themselves are device checks (LIVE-CHECKLIST, step 24r).
@MainActor @Suite(.serialized) struct ContextFolderWiringTests {
    private static let tokenText = "test-token-not-real-0024"
    private static let first = "000000000001"
    private static let second = "000000000002"

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    private final class Counter {
        private(set) var value = 0
        func bump() { value += 1 }
    }

    /// How Settings shows a folder: "~" for the real home folder and what is under it,
    /// else the full path. A signed, sandboxed test host keeps its temp folder under home.
    private func display(_ url: URL) -> String {
        var home = FileManager.default.homeDirectoryForCurrentUser
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            home = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        let target = url.standardizedFileURL.pathComponents
        let base = home.standardizedFileURL.pathComponents
        guard target.count >= base.count, Array(target[..<base.count]) == base else {
            return url.standardizedFileURL.path
        }
        let rest = target[base.count...]
        return rest.isEmpty ? "~" : "~/" + rest.joined(separator: "/")
    }

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let staging: URL
        let work: URL
        let home: URL
        let archive: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-ctx-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            staging = base.appendingPathComponent("Staging", isDirectory: true)
            work = base.appendingPathComponent("WorkMeetings", isDirectory: true)
            home = base.appendingPathComponent("HomeMeetings", isDirectory: true)
            archive = base.appendingPathComponent("Archive", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            for context in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(context, isDirectory: true), withIntermediateDirectories: true)
            }
            for url in [support, work, home, archive] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }

        func cleanUp() {
            // A read-only folder from a test must be writable to be removed.
            for url in [work, home, archive, base.appendingPathComponent("ReadOnly", isDirectory: true)] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            try? FileManager.default.removeItem(at: base)
        }

        func standard(_ context: String) -> URL { root.appendingPathComponent(context, isDirectory: true) }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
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

    /// A finished call with a transcript and notes ("Budget agreed") in `parent`.
    @discardableResult
    private func meeting(in parent: URL, name: String, title: String) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "\#(title)", "mode": "call", "started_at": "2026-11-20T14:00:00Z", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try wav(seconds: 90).write(to: url.appendingPathComponent("far_remote.wav"))
        let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}, {"start": 4.0, "end": 6.0, "text": "hi", "speaker": "YOU", "words": []}], "diarization": []}"#
        try Data(transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
        try Data("# Transcript\n\n**[00:00:01] REMOTE-1:** hello there\n".utf8)
            .write(to: url.appendingPathComponent("transcript.md"))
        try Data("## Summary\n- Budget agreed\n".utf8).write(to: url.appendingPathComponent("notes.md"))
        return url
    }

    private func makeLibrary(_ folders: Folders, host: String, access: ContextFolderAccess,
                         watches: Bool = false) -> MacLibraryModel {
        MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName, contextFolders: access, watches: watches)
    }

    private func makeRecorder(_ folders: Folders, access: ContextFolderAccess) async -> MacRecorderModel {
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: nil, contextFolders: access)
        await model.launch()
        return model
    }

    private func record(_ model: MacRecorderModel, to destination: String, title: String) async {
        #expect(model.chooseDestinationForTesting(destination))
        model.setTitleForTesting(title)
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }

    private func choose(_ access: ContextFolderAccess, _ context: String, _ folder: URL,
                        _ folders: Folders) -> String? {
        access.chooseForTesting(context: context, folder: folder, meetingsRoot: folders.root)
    }

    private func register(_ host: String) {
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
    }

    private func makeServices(_ access: ContextFolderAccess, root: URL?) -> (AppServices, UserDefaults, String) {
        let suite = "earshot.tests.\(UUID().uuidString.lowercased())"
        let defaults = UserDefaults(suiteName: suite)!
        let services = AppServices.testing(protocolClasses: [StubURLProtocol.self], defaults: defaults,
                                           tokenStore: MemoryTokenStore(), contextFolders: access)
        services.meetingsFolder.useFolderForTesting(root)
        return (services, defaults, suite)
    }

    // MARK: Settings and the stored list

    @Test func settingsShowsStandardFoldersByDefault() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let (services, defaults, suite) = makeServices(.forTesting(), root: folders.root)
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsViewModel(services: services)
        await model.load()
        #expect(model.contextFolderLines.map(\.id) == ["business", "personal"])
        #expect(model.contextFolderLines.map(\.title) == ["Business folder", "Personal folder"])
        #expect(model.contextFolderLines.map(\.path)
                == [display(folders.standard("business")),
                    display(folders.standard("personal"))])
        #expect(model.contextFolderLines.allSatisfy { !$0.isMissing })
        #expect(model.earlierFolderLines.isEmpty)
    }

    @Test func noContextFoldersMeansNothingWritten() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "none.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: folders.standard("business"), name: "2026-11-20_140000_x", title: "X")
        try meeting(in: folders.standard("personal"), name: "2026-11-20_150000_y", title: "Y")
        let access = ContextFolderAccess.forTesting()
        #expect(access.resolve().isEmpty)
        #expect(access.storedDataForTesting == nil)
        #expect(access.heldCountForTesting == 0)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(Set(library.rowIDsForTesting) == ["business/2026-11-20_140000_x", "personal/2026-11-20_150000_y"])
        #expect(access.storedDataForTesting == nil)
        #expect(access.heldCountForTesting == 0)
        #expect(library.folderNoticesForTesting.isEmpty)
    }

    @Test func choosingStoresTheListAndHoldsAccess() throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let stored = try #require(access.storedDataForTesting)
        #expect(String(decoding: stored, as: UTF8.self).contains("\"name\":\"business\""))
        #expect(access.currentIDForTesting(context: "business") == Self.first)
        #expect(access.currentIDForTesting(context: "personal") == nil)
        #expect(access.heldCountForTesting == 1)
    }

    @Test func resolveTwiceHoldsOneAccessPerFolder() throws {
        final class Counts: @unchecked Sendable {
            private let lock = NSLock()
            private var started = 0
            private var stopped = 0
            func start() { lock.withLock { started += 1 } }
            func stop() { lock.withLock { stopped += 1 } }
            var balance: Int { lock.withLock { started - stopped } }
        }
        let folders = try Folders()
        defer { folders.cleanUp() }
        let counts = Counts()
        let plain = FolderBookmarks.plainPaths
        let counting = FolderBookmarks(
            make: plain.make, resolve: plain.resolve,
            startAccess: { url in counts.start(); return plain.startAccess(url) },
            stopAccess: { url in counts.stop(); plain.stopAccess(url) })
        var next = 0
        let access = ContextFolderAccess(preferences: MemoryPreferenceStore(), bookmarks: counting, newID: {
            next += 1
            return String(format: "%012lx", next)
        })
        #expect(choose(access, "business", folders.work, folders) == nil)
        access.resolve()
        access.resolve()
        #expect(access.heldCountForTesting == 1)
        #expect(counts.balance == 1)
        #expect(choose(access, "business", folders.home, folders) == nil)
        #expect(access.heldCountForTesting == 2)
        #expect(counts.balance == 2)
        #expect(access.remove(earlierID: Self.first))
        #expect(access.heldCountForTesting == 1)
        #expect(counts.balance == 1)
        try FileManager.default.removeItem(at: folders.home)
        access.resolve()
        #expect(access.heldCountForTesting == 0)
        #expect(counts.balance == 0)
    }

    // MARK: After a choice

    @Test func recordingToBusinessLandsInTheChosenFolder() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let model = await makeRecorder(folders, access: access)
        await record(model, to: "business", title: "Chosen")
        #expect(folders.names(folders.work).count == 1)
        #expect(folders.names(folders.standard("business")).isEmpty)
    }

    @Test func importToAChosenFolderReturnsItsKey() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let source = try meeting(in: folders.base.appendingPathComponent("Source", isDirectory: true),
                                 name: "2026-11-28_090000_imp", title: "Imported")
        let bundle = folders.base.appendingPathComponent("imp.earshotmeeting")
        try MacBundleImportModel.writeBundleForTesting(meetingFolder: source, to: bundle)
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let key = MacBundleImportModel.importForTesting(
            bundle: bundle, meetingsRoot: folders.root, contextFolders: access, destination: "business")
        #expect(key.hasPrefix("business@\(Self.first)/"))
        #expect(folders.names(folders.work).count == 1)
        #expect(folders.names(folders.standard("business")).isEmpty)
    }

    @Test func moveFromEarlierToBusinessLandsInChosenFolder() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "move.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_old"
        try meeting(in: folders.standard("business"), name: name, title: "Old")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let moved = await library.moveAndWaitForTesting(["business/" + name], to: "business")
        #expect(moved)
        #expect(library.message == nil)
        #expect(folders.names(folders.work) == [name])
        #expect(folders.names(folders.standard("business")).isEmpty)
        let newKey = "business@\(Self.first)/" + name
        #expect(library.rowIDsForTesting == [newKey])
        #expect(library.moveChoicesForTesting([newKey])
                == ["business:Business:disabled", "personal:Personal:enabled", "root:Other:enabled"])
    }

    @Test func moveToAnUnreachableBusinessIsRefusedWhole() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "refuse.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_stay"
        let url = try meeting(in: folders.standard("personal"), name: name, title: "Stay")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        try FileManager.default.removeItem(at: folders.work)
        await library.refreshAndWaitForTesting()
        let moved = await library.moveAndWaitForTesting(["personal/" + name], to: "business")
        #expect(!moved)
        #expect(library.message == "The folder for that context cannot be found. Reconnect its disk, or choose the folder again in SoundMargin's Settings. Nothing was changed.")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: Earlier folders

    @Test func standardBusinessMeetingStaysListedAsEarlier() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "earlier.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: folders.standard("business"), name: "2026-11-20_140000_old", title: "Old")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        try meeting(in: folders.work, name: "2026-11-21_140000_new", title: "New")
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(Set(library.rowIDsForTesting)
                == ["business/2026-11-20_140000_old", "business@\(Self.first)/2026-11-21_140000_new"])
        #expect(library.sidebar.first { $0.id == "business" }?.count == 2)
    }

    @Test func earlierFolderMeetingWorksInPlace() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "inplace.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_kept"
        let url = try meeting(in: folders.archive, name: name, title: "Kept")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.archive, folders) == nil)
        #expect(choose(access, "business", folders.work, folders) == nil)
        #expect(access.earlierIDsForTesting(context: "business") == [Self.first])
        let key = "business@\(Self.first)/" + name
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.rowIDsForTesting == [key])
        await library.selectAndWaitForTesting(key)
        #expect(library.detailTranscriptForTesting?.contains("REMOTE-1: hello there") == true)
        #expect(library.detailNotesForTesting == "## Summary\n- Budget agreed\n")
        #expect(library.detailPlaybackFileNamesForTesting == ["far_remote.wav"])

        library.searchText = "budget"
        await library.search()
        #expect(library.searchRows.map(\.id) == [key])
        library.searchText = ""

        let renamed = await library.rename(key: key, to: "Renamed")
        #expect(renamed)
        await library.refreshAndWaitForTesting()
        #expect(library.rowTitlesForTesting == ["Renamed"])

        library.copyRecordingPointer(key: key)
        let pointer = try #require(library.pasteboardStringForTesting)
        #expect(pointer.hasPrefix("**Recording**: "))
        #expect(pointer.hasSuffix("/Archive/" + name + "/"))

        let removed = await library.deleteRecording(key: key)
        #expect(removed)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathComponent("far_remote.wav").path))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func changingAgainKeepsEarlierFoldersWithMeetings() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "again.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_w"
        try meeting(in: folders.work, name: name, title: "W")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        #expect(choose(access, "business", folders.home, folders) == nil)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(access.earlierIDsForTesting(context: "business") == [Self.first])
        #expect(library.rowIDsForTesting == ["business@\(Self.first)/" + name])
    }

    @Test func emptyEarlierFolderIsDroppedAndNoFileTouched() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "empty.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        #expect(choose(access, "business", folders.home, folders) == nil)
        #expect(access.earlierIDsForTesting(context: "business") == [Self.first])
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(access.earlierIDsForTesting(context: "business").isEmpty)
        #expect(FileManager.default.fileExists(atPath: folders.work.path))
        #expect(folders.names(folders.work).isEmpty)
    }

    @Test func pruneWaitsWhileDelivering() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "prune.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        #expect(choose(access, "business", folders.home, folders) == nil)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        library.setDeliveringForTesting(true)
        await library.refreshAndWaitForTesting()
        #expect(access.earlierIDsForTesting(context: "business") == [Self.first])
        library.setDeliveringForTesting(false)
        await library.refreshAndWaitForTesting()
        #expect(access.earlierIDsForTesting(context: "business").isEmpty)
    }

    @Test func unreachableEarlierFolderIsSilentAndRemovable() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "gone.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: folders.archive, name: "2026-11-20_140000_a", title: "A")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.archive, folders) == nil)
        #expect(choose(access, "business", folders.work, folders) == nil)
        try FileManager.default.removeItem(at: folders.archive)

        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.rowIDsForTesting.isEmpty)
        #expect(library.folderNoticesForTesting.isEmpty)
        #expect(library.message == nil)

        let (services, defaults, suite) = makeServices(access, root: folders.root)
        defer { defaults.removePersistentDomain(forName: suite) }
        let changes = Counter()
        let model = SettingsViewModel(services: services, onContextFoldersChanged: { changes.bump() })
        await model.load()
        #expect(model.earlierFolderLines.map(\.id) == [Self.first])
        #expect(model.earlierFolderLines.map(\.text)
                == ["Earlier Business folder \(display(folders.archive)) cannot be found."])
        model.removeEarlierFolder(id: Self.first)
        #expect(model.earlierFolderLines.isEmpty)
        #expect(changes.value == 1)
        try FileManager.default.createDirectory(at: folders.archive, withIntermediateDirectories: true)
        await model.load()
        #expect(model.earlierFolderLines.isEmpty)
        #expect(access.earlierIDsForTesting(context: "business").isEmpty)
    }

    @Test func transcriptionPassReachesAChosenFolderMeeting() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "pass.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: { _ in .answer(status: 503) })
        defer { StubURLProtocol.unregister(host: host) }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        // The app's own recording, delivered to the chosen folder: a pass takes it without being asked.
        // (A meeting another tool wrote is left alone until the user takes it.)
        let model = await makeRecorder(folders, access: access)
        await record(model, to: "business", title: "Chosen")
        let name = try #require(folders.names(folders.work).first)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        await library.transcription.runPassAndWaitForTesting()
        #expect(library.transcription.row(id: "business@\(Self.first)/" + name) != nil)
    }

    @Test func sameNamedMeetingsInBothFoldersAreBothRows() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "same.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_x"
        let old = try meeting(in: folders.standard("business"), name: name, title: "Old")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let chosen = try meeting(in: folders.work, name: name, title: "New")
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        let chosenKey = "business@\(Self.first)/" + name
        #expect(Set(library.rowIDsForTesting) == ["business/" + name, chosenKey])
        let deleted = await library.delete(key: chosenKey)
        #expect(deleted)
        #expect(!FileManager.default.fileExists(atPath: chosen.path))
        #expect(FileManager.default.fileExists(atPath: old.path))
        await library.refreshAndWaitForTesting()
        #expect(library.rowIDsForTesting == ["business/" + name])
    }

    @Test func libraryWatchesAChosenFolder() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "watch.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let library = makeLibrary(folders, host: host, access: access, watches: true)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.rowIDsForTesting.isEmpty)
        var found = false
        for round in 0..<20 where !found {
            try meeting(in: folders.work, name: "2026-11-2\(round % 10)_14000\(round % 10)_w\(round)", title: "W")
            for _ in 0..<10 {
                if library.rowIDsForTesting.contains(where: { $0.hasPrefix("business@\(Self.first)/") }) {
                    found = true
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        #expect(found)
    }

    // MARK: Refusals

    @Test func refusalsShowTheirMessageAndChangeNothing() throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        #expect(choose(access, "personal", folders.home, folders) == nil)
        let before = access.storedDataForTesting

        let inner = folders.standard("business").appendingPathComponent("2026-11-20_140000_m", isDirectory: true)
        try meeting(in: folders.standard("business"), name: "2026-11-20_140000_m", title: "M")
        let insideMeetings = folders.root.appendingPathComponent("Sub", isDirectory: true)
        let insideWork = folders.work.appendingPathComponent("Inner", isDirectory: true)
        let readOnly = folders.base.appendingPathComponent("ReadOnly", isDirectory: true)
        for url in [insideMeetings, insideWork, readOnly] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)

        let cases: [(String, URL, String)] = [
            ("business", folders.root,
             "This is the meetings folder. Choose a folder of its own for Business meetings."),
            ("business", inner,
             "This folder is a meeting, or is inside one. Choose the folder that holds your meetings."),
            ("business", insideMeetings,
             "This folder is inside the meetings folder. Choose a folder outside it, or the meetings folder's own business folder."),
            ("business", folders.home,
             "This folder is used for Personal meetings. Choose a different folder for Business meetings."),
            ("personal", insideWork,
             "This folder is inside the folder for Business meetings. Choose a folder outside it."),
            ("business", folders.base,
             "This folder holds the meetings folder or another folder SoundMargin uses. Choose another folder."),
            ("business", readOnly, "SoundMargin cannot write to this folder. Choose another folder."),
        ]
        for (context, folder, message) in cases {
            #expect(choose(access, context, folder, folders) == message)
            #expect(access.storedDataForTesting == before)
        }
    }

    @Test func meetingsFolderChooserRefusesAnOverlap() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        let (services, defaults, suite) = makeServices(access, root: folders.root)
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(choose(access, "business", folders.work, folders) == nil)
        let model = SettingsViewModel(services: services)
        await model.load()
        model.chooseMeetingsFolderForTesting(url: folders.base, bookmark: Data("x".utf8))
        #expect(model.message == "This folder overlaps the folder for Business meetings. Choose another meetings folder.")
        // The refusal is observed: clearing it invalidates a reader of `message`.
        let flag = Flag()
        withObservationTracking { _ = model.message } onChange: { flag.set() }
        model.revert()
        #expect(flag.isSet)
        #expect(model.message == nil)
        #expect(defaults.data(forKey: "earshot.meetings-folder-bookmark") == nil)
    }

    // MARK: A missing current folder

    private func missingLine(_ folders: Folders) -> String {
        "The Business folder (\(display(folders.work))) cannot be found. "
            + "Reconnect its disk, or choose the folder again in Settings. Recording to Business is off until then."
    }

    @Test func libraryShowsTheUnreachableFolderLine() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "line.earmark.example.invalid"
        register(host)
        defer { StubURLProtocol.unregister(host: host) }
        try meeting(in: folders.standard("business"), name: "2026-11-20_140000_s", title: "S")
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        try FileManager.default.removeItem(at: folders.work)
        let library = makeLibrary(folders, host: host, access: access)
        defer { library.releasePasteboardForTesting() }
        await library.refreshAndWaitForTesting()
        #expect(library.folderNoticesForTesting == [missingLine(folders)])
        #expect(library.rowIDsForTesting == ["business/2026-11-20_140000_s"])
    }

    @Test func recordRefusedWhenBusinessFolderIsUnreachable() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        try FileManager.default.removeItem(at: folders.work)
        let model = await makeRecorder(folders, access: access)
        #expect(model.chooseDestinationForTesting("business"))
        await model.startTapped()
        #expect(model.startErrorText == "The Business folder cannot be found. Reconnect its disk, or choose another folder for Business in SoundMargin's Settings. Nothing was recorded.")
        #expect(model.startFailureMessagesForTesting == ["The Business folder cannot be found. Reconnect its disk, or choose another folder for Business in SoundMargin's Settings. Nothing was recorded."])
        #expect(model.activityName == "idle")
        #expect(folders.names(folders.staging).isEmpty)
        await record(model, to: "personal", title: "P")
        await record(model, to: "root", title: "R")
        #expect(folders.names(folders.standard("personal")).count == 1)
        #expect(folders.names(folders.root).contains { $0 != "business" && $0 != "personal" })
    }

    @Test func recordPanelLineFollowsSaveTo() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        try FileManager.default.removeItem(at: folders.work)
        let model = await makeRecorder(folders, access: access)
        #expect(model.chooseDestinationForTesting("business"))
        model.menuOpened()
        #expect(model.contextFolderNoticeText
                == "The Business folder (\(display(folders.work))) cannot be found. Choose another place in Save to, or reconnect the disk.")
        #expect(model.chooseDestinationForTesting("personal"))
        #expect(model.contextFolderNoticeText == nil)
    }

    @Test func deliveryWaitsForAnUnreachableBusinessFolderAndDeliversPersonal() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let access = ContextFolderAccess.forTesting()
        #expect(choose(access, "business", folders.work, folders) == nil)
        let model = await makeRecorder(folders, access: access)
        #expect(model.chooseDestinationForTesting("business"))
        model.setTitleForTesting("Waits")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        try FileManager.default.removeItem(at: folders.work)
        await model.stopTapped()
        let waiting = "A recording is kept in SoundMargin because its folder cannot be found. SoundMargin moves it there when the folder is back, or after you choose the folder again in Settings."
        #expect(model.noticeText?.contains(waiting) == true)
        #expect(model.waitingCount == 1)

        await record(model, to: "personal", title: "Now")
        #expect(folders.names(folders.standard("personal")).count == 1)
        #expect(model.waitingCount == 1)

        try FileManager.default.createDirectory(at: folders.work, withIntermediateDirectories: true)
        await model.deliverIfWaitingForContextFolder()
        #expect(folders.names(folders.work).count == 1)
        #expect(model.waitingCount == 0)
        #expect(model.noticeText?.contains(waiting) != true)
    }
}
