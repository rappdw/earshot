import Foundation
import Testing
import EarshotCore

struct MeetingLocatorTests {
    @Test func phoneLocatorScansWhatItScannedBefore() async throws {
        let root = URL(fileURLWithPath: "/Users/alex/Meetings", isDirectory: true)
        let locator = MeetingLocator.phone(root: root)
        let layout = try #require(await locator.layout())
        #expect(layout.isStandard)
        #expect(layout.meetingsFolder == root)
        #expect(layout.locations == MeetingLibrary(roots: [MeetingsRoot(url: root)],
                                                   timeZone: TimeZone(identifier: "UTC")!).locations)
    }

    @Test func phoneLocatorFindsAFolderByNameInTheMeetingsFolder() async throws {
        try LibraryFixtures.withDirectory { dir in
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("2026-11-28_090000_x"),
                                                    withIntermediateDirectories: true)
            let locator = MeetingLocator.phone(root: dir)
            let found = locator.folder("2026-11-28_090000_x", .standard(dir))
            #expect(found?.url.standardizedFileURL == dir.appendingPathComponent("2026-11-28_090000_x").standardizedFileURL)
            #expect(locator.folder("business/2026-11-28_090000_x", .standard(dir)) == nil)
            #expect(locator.folder("missing", .standard(dir)) == nil)
        }
    }

    @Test func macLocatorKeysAndFindsByLayout() async throws {
        try LibraryFixtures.withDirectory { dir in
            let work = dir.appendingPathComponent("Work", isDirectory: true)
            try FileManager.default.createDirectory(at: work.appendingPathComponent("m1"), withIntermediateDirectories: true)
            let layout = MeetingsLayout(meetingsFolder: dir, contexts: [
                ContextFolders(context: .business, current: .chosen(
                    ChosenFolder(id: ContextLayoutIDs.business, url: work, displayPath: "x")))])
            let locator = MeetingLocator.mac(layout: { layout })
            #expect(locator.folder("business@\(ContextLayoutIDs.business)/m1", layout)?.name == "m1")
            #expect(locator.folder("business/m1", layout) == nil)
        }
        let nothing = MeetingLocator.mac(root: { nil })
        #expect(await nothing.layout() == nil)
        let some = MeetingLocator.mac(root: { URL(fileURLWithPath: "/m") })
        #expect(await some.layout() == .standard(URL(fileURLWithPath: "/m")))
    }
}
