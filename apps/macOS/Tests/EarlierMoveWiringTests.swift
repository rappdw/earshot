import Foundation
import Testing
@testable import EarshotMac

/// Moving a context's earlier meetings through the app's own types, over real
/// files, plain-path bookmarks and the stub transport: nothing leaves the
/// process. The move is driven through the Settings model's seams, each of
/// which awaits the task it started, so no test depends on timing.
@MainActor @Suite(.serialized) struct EarlierMoveWiringTests {
    private static let tokenText = "test-token-not-real-0024"
    private static let first = "000000000001"
    private static let moveBusy = "This meeting is being changed. Try again in a moment."
    private static let importBusy = "SoundMargin is importing a meeting. Try again when the import is finished."

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let work: URL
        let archive: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-earlier-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            work = base.appendingPathComponent("WorkMeetings", isDirectory: true)
            archive = base.appendingPathComponent("Archive", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            for context in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(context, isDirectory: true), withIntermediateDirectories: true)
            }
            for url in [support, work, archive] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func standard(_ context: String) -> URL { root.appendingPathComponent(context, isDirectory: true) }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }
    }

    /// A finished meeting with a transcript and notes, so no pass has work to do for it.
    @discardableResult
    private func meeting(in parent: URL, name: String, title: String) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "\#(title)", "mode": "call", "started_at": "2026-11-20T14:00:00Z", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": 5400.0}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        try Data("# Transcript\n\n**[00:00:01] REMOTE-1:** hello there\n".utf8)
            .write(to: url.appendingPathComponent("transcript.md"))
        try Data("## Summary\n- Budget agreed\n".utf8).write(to: url.appendingPathComponent("notes.md"))
        return url
    }

    @MainActor private struct Rig {
        let folders: Folders
        let access: ContextFolderAccess
        let library: MacLibraryModel
        let settings: SettingsViewModel
        let defaults: UserDefaults
        let suite: String
        let host: String

        func cleanUp() {
            library.releasePasteboardForTesting()
            StubURLProtocol.unregister(host: host)
            defaults.removePersistentDomain(forName: suite)
            folders.cleanUp()
        }
    }

    private func rig(_ folders: Folders, host: String) -> Rig {
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        let access = ContextFolderAccess.forTesting()
        let suite = "earshot.tests.\(UUID().uuidString.lowercased())"
        let defaults = UserDefaults(suiteName: suite)!
        let services = AppServices.testing(protocolClasses: [StubURLProtocol.self], defaults: defaults,
                                           tokenStore: MemoryTokenStore(), contextFolders: access)
        services.meetingsFolder.useFolderForTesting(folders.root)
        let library = MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName, contextFolders: access, watches: false)
        let settings = library.settingsModelForTesting(services: services)
        return Rig(folders: folders, access: access, library: library, settings: settings,
                   defaults: defaults, suite: suite, host: host)
    }

    private func choose(_ rig: Rig, _ folder: URL) {
        #expect(rig.access.chooseForTesting(context: "business", folder: folder, meetingsRoot: rig.folders.root) == nil)
    }

    private let oldA = "2026-11-20_140000_old-a"
    private let oldB = "2026-11-21_140000_old-b"

    // MARK: The sheet

    @Test func choosingANewFolderOffersTheMove() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "offer.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        await r.settings.load()
        #expect(r.settings.earlierPromptTitleForTesting == nil)

        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        #expect(r.settings.earlierPromptTitleForTesting == "Move 2 existing Business meetings to WorkMeetings?")
        let message = try #require(r.settings.earlierPromptMessageForTesting)
        #expect(message.contains("Meetings not moved stay in the library where they are."))
        #expect(message.contains("Each meeting folder is moved into WorkMeetings."))
        #expect(r.settings.earlierCountForTesting("business") == 2)
        #expect(folders.names(folders.work).isEmpty)
    }

    @Test func notNowMovesNothing() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "notnow.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        #expect(r.settings.earlierPromptTitleForTesting != nil)
        r.settings.dismissEarlierMoveSheet()
        #expect(r.settings.earlierMoveSheet == nil)
        #expect(folders.names(folders.work).isEmpty)
        #expect(folders.names(folders.standard("business")) == [oldA, oldB])
        #expect(r.settings.earlierTextForTesting("business") == "2 meetings in earlier folders")
        #expect(r.settings.canMoveEarlierMeetings)
    }

    @Test func choosingWithNoEarlierMeetingsOffersNothing() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "none.earmark.example.invalid")
        defer { r.cleanUp() }
        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        #expect(r.settings.earlierMoveSheet == nil)
        #expect(r.settings.earlierCountForTesting("business") == 0)
        #expect(r.settings.earlierTextForTesting("business") == nil)
    }

    @Test func refusedChoiceOffersNothing() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "refused.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        await r.settings.applyContextFolderAndWaitForTesting(folders.root, contextName: "business")
        #expect(r.settings.contextFolderMessage != nil)
        #expect(r.settings.earlierMoveSheet == nil)
        #expect(r.access.earlierIDsForTesting(context: "business").isEmpty)
    }

    @Test func choosingTheSameFolderAgainOffersNothing() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "same.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        choose(r, folders.work)
        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        #expect(r.settings.earlierMoveSheet == nil)
    }

    // MARK: The count and the button

    @Test func settingsShowsTheCountBesideTheContext() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "count.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.archive, name: oldB, title: "B")
        choose(r, folders.archive)
        choose(r, folders.work)
        await r.settings.load()
        #expect(r.settings.earlierCountForTesting("business") == 2)
        #expect(r.settings.earlierTextForTesting("business") == "2 meetings in earlier folders")
        #expect(r.settings.earlierCountForTesting("personal") == 0)
        #expect(r.settings.earlierTextForTesting("personal") == nil)
    }

    @Test func noCountLineWhenNothingToMove() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "zero.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        await r.settings.load()
        #expect(r.settings.earlierCountForTesting("business") == 0)
        #expect(r.settings.earlierTextForTesting("business") == nil)
        choose(r, folders.work)
        try meeting(in: folders.work, name: oldB, title: "Current")
        await r.settings.refreshEarlierCountsForTesting()
        #expect(r.settings.earlierCountForTesting("business") == 1)
        #expect(r.settings.earlierTextForTesting("business") == "1 meeting in earlier folders")
    }

    @Test func withoutAMoveWiredNothingIsOffered() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "unwired.earmark.example.invalid")
        defer { r.cleanUp() }
        let suite = "earshot.tests.\(UUID().uuidString.lowercased())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let services = AppServices.testing(protocolClasses: [StubURLProtocol.self], defaults: defaults,
                                           tokenStore: MemoryTokenStore(), contextFolders: r.access)
        services.meetingsFolder.useFolderForTesting(folders.root)
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        let plain = SettingsViewModel(services: services)
        #expect(!plain.canMoveEarlierMeetings)
        await plain.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        #expect(plain.earlierMoveSheet == nil)
    }

    @Test func buttonRecountsBeforeTheSheet() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "recount.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        choose(r, folders.work)
        await r.settings.load()
        #expect(r.settings.earlierCountForTesting("business") == 2)
        // One meeting leaves the folder behind Settings' back.
        try FileManager.default.removeItem(at: folders.standard("business").appendingPathComponent(oldA))
        await r.settings.offerEarlierMoveAndWaitForTesting("business")
        #expect(r.settings.earlierPromptTitleForTesting == "Move 1 existing Business meeting to WorkMeetings?")
        r.settings.dismissEarlierMoveSheet()
        // None left: the line goes and no sheet opens.
        try FileManager.default.removeItem(at: folders.standard("business").appendingPathComponent(oldB))
        await r.settings.offerEarlierMoveAndWaitForTesting("business")
        #expect(r.settings.earlierMoveSheet == nil)
        #expect(r.settings.earlierCountForTesting("business") == 0)
        #expect(r.settings.earlierTextForTesting("business") == nil)
    }

    // MARK: The move

    @Test func moveRunsAndShowsTheResult() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "move.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        await r.library.refreshAndWaitForTesting()
        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        await r.settings.confirmEarlierMoveAndWaitForTesting()

        #expect(r.settings.earlierResultForTesting == "Moved 2 of 2 meetings to WorkMeetings.")
        #expect(folders.names(folders.work) == [oldA, oldB])
        #expect(folders.names(folders.standard("business")).isEmpty)
        #expect(!r.settings.isMovingEarlierMeetings)
        #expect(r.settings.earlierMoveProgressText == nil)
        #expect(r.settings.earlierCountForTesting("business") == 0)
        #expect(r.settings.earlierTextForTesting("business") == nil)
        await r.library.refreshAndWaitForTesting()
        #expect(Set(r.library.rowIDsForTesting)
                == ["business@\(Self.first)/" + oldA, "business@\(Self.first)/" + oldB])
        r.settings.dismissEarlierMoveSheet()
        #expect(r.settings.earlierMoveSheet == nil)
    }

    @Test func progressShowsEachMeeting() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "progress.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        await r.settings.applyContextFolderAndWaitForTesting(folders.work, contextName: "business")
        await r.settings.confirmEarlierMoveAndWaitForTesting()
        #expect(r.settings.earlierProgressLogForTesting
                == ["Moving 1 of 2 meetings\u{2026}", "Moving 2 of 2 meetings\u{2026}"])
    }

    @Test func refusedMeetingIsListedAndStays() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "clash.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "Old \u{201C}B\u{201D}")
        try meeting(in: folders.work, name: oldB, title: "Already here")
        choose(r, folders.work)
        await r.settings.offerEarlierMoveAndWaitForTesting("business")
        #expect(r.settings.earlierPromptTitleForTesting == "Move 2 existing Business meetings to WorkMeetings?")
        await r.settings.confirmEarlierMoveAndWaitForTesting()
        #expect(r.settings.earlierResultForTesting
                == "Moved 1 of 2 meetings to WorkMeetings.\n"
                + "\u{201C}Old \u{201C}B\u{201D}\u{201D}: A folder with the same name is already there. Neither folder was changed.")
        #expect(folders.names(folders.standard("business")) == [oldB])
        #expect(folders.names(folders.work) == [oldA, oldB])
        // What is left is still counted.
        #expect(r.settings.earlierTextForTesting("business") == "1 meeting in earlier folders")
    }

    @Test func secondRunTakesWhatIsLeft() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "again.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("business"), name: oldB, title: "B")
        let clash = try meeting(in: folders.work, name: oldB, title: "Already here")
        choose(r, folders.work)
        await r.settings.offerEarlierMoveAndWaitForTesting("business")
        await r.settings.confirmEarlierMoveAndWaitForTesting()
        #expect(r.settings.earlierResultForTesting?.hasPrefix("Moved 1 of 2 meetings to WorkMeetings.") == true)
        r.settings.dismissEarlierMoveSheet()
        try FileManager.default.removeItem(at: clash)

        await r.settings.offerEarlierMoveAndWaitForTesting("business")
        #expect(r.settings.earlierPromptTitleForTesting == "Move 1 existing Business meeting to WorkMeetings?")
        await r.settings.confirmEarlierMoveAndWaitForTesting()
        #expect(r.settings.earlierResultForTesting == "Moved 1 of 1 meetings to WorkMeetings.")
        #expect(folders.names(folders.work) == [oldA, oldB])
        #expect(folders.names(folders.standard("business")).isEmpty)
    }

    @Test func emptiedChosenEarlierFolderIsDroppedAfterTheRun() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "drop.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.archive, name: oldA, title: "A")
        choose(r, folders.archive)
        choose(r, folders.work)
        #expect(r.access.earlierIDsForTesting(context: "business") == [Self.first])
        await r.library.refreshAndWaitForTesting()
        let key = "business@\(Self.first)/" + oldA
        #expect(r.library.rowIDsForTesting == [key])

        let text = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(text == "Moved 1 of 1 meetings to WorkMeetings.")
        #expect(folders.names(folders.work) == [oldA])
        // The folder is left alone on disk, and forgotten by the list.
        #expect(FileManager.default.fileExists(atPath: folders.archive.path))
        #expect(folders.names(folders.archive).isEmpty)
        await r.library.refreshAndWaitForTesting()
        #expect(r.access.earlierIDsForTesting(context: "business").isEmpty)
    }

    @Test func standardFolderIsKeptWhenEmptied() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "keep.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        choose(r, folders.work)
        await r.library.refreshAndWaitForTesting()
        let text = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(text == "Moved 1 of 1 meetings to WorkMeetings.")
        await r.library.refreshAndWaitForTesting()
        #expect(FileManager.default.fileExists(atPath: folders.standard("business").path))
        #expect(folders.names(folders.standard("business")).isEmpty)
        #expect(r.access.currentIDForTesting(context: "business") == Self.first)
        // Nothing is left to move, and asking says so.
        let again = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(again == "There are no meetings in earlier Business folders to move.")
    }

    @Test func selectionFollowsAMovedMeeting() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "select.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        choose(r, folders.work)
        await r.library.refreshAndWaitForTesting()
        await r.library.selectAndWaitForTesting("business/" + oldA)
        #expect(r.library.selectedKeysForTesting == ["business/" + oldA])
        let text = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(text == "Moved 1 of 1 meetings to WorkMeetings.")
        #expect(r.library.selectedKeysForTesting == ["business@\(Self.first)/" + oldA])
        #expect(r.library.detailNotesForTesting == "## Summary\n- Budget agreed\n")
    }

    // MARK: Refusals

    @Test func moveIsRefusedWholeWhileImporting() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "import.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        choose(r, folders.work)
        r.library.setImportingForTesting(true)
        let text = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(text == Self.importBusy)
        #expect(folders.names(folders.standard("business")) == [oldA])
        #expect(folders.names(folders.work).isEmpty)
    }

    @Test func moveToIsRefusedWhileEarlierMoveRuns() async throws {
        let folders = try Folders()
        let r = rig(folders, host: "busy.earmark.example.invalid")
        defer { r.cleanUp() }
        try meeting(in: folders.standard("business"), name: oldA, title: "A")
        try meeting(in: folders.standard("personal"), name: oldB, title: "B")
        choose(r, folders.work)
        await r.library.refreshAndWaitForTesting()
        r.library.setMovingEarlierForTesting(true)
        let moved = await r.library.moveAndWaitForTesting(["personal/" + oldB], to: "business")
        #expect(!moved)
        #expect(r.library.message == Self.moveBusy)
        let text = await r.library.moveEarlierAndWaitForTesting("business")
        #expect(text == Self.moveBusy)
        #expect(folders.names(folders.standard("business")) == [oldA])
        #expect(folders.names(folders.standard("personal")) == [oldB])
        #expect(folders.names(folders.work).isEmpty)
        // Once the run is over, Move to works again.
        r.library.setMovingEarlierForTesting(false)
        let after = await r.library.moveAndWaitForTesting(["personal/" + oldB], to: "business")
        #expect(after)
    }
}
