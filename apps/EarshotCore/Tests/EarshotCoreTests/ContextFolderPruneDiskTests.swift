import Foundation
import Testing
import EarshotCore

struct ContextFolderPruneDiskTests {
    private func tree(_ url: URL) -> [String] {
        let walker = FileManager.default.enumerator(atPath: url.path)
        return ((walker?.allObjects as? [String]) ?? []).sorted()
    }

    @Test func pruningTouchesNoFile() throws {
        try LibraryFixtures.withDirectory { base in
            let meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            let work = base.appendingPathComponent("Work", isDirectory: true)
            let old = base.appendingPathComponent("Old", isDirectory: true)
            for url in [meetings.appendingPathComponent("business"), meetings.appendingPathComponent("personal"), work, old] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_x")
            let list = ContextFolderList.empty
                .choosing(StoredContextFolder(id: ContextLayoutIDs.other, bookmark: Data([1]), path: "~/Old"), for: .business)
                .choosing(StoredContextFolder(id: ContextLayoutIDs.business, bookmark: Data([2]), path: "~/Work"), for: .business)
            let layout = list.layout(meetingsFolder: meetings,
                                     resolved: [ContextLayoutIDs.business: work, ContextLayoutIDs.other: old])
            let scan = try MeetingLibrary(layout: layout, timeZone: TimeZone(identifier: "UTC")!).scan()
            let empty = layout.emptyEarlierIDs(in: scan)
            #expect(empty == [ContextLayoutIDs.other])
            let before = tree(base)
            let pruned = list.pruning(emptyEarlierIDs: empty)
            _ = pruned.encoded()
            #expect(tree(base) == before)
            #expect(FileManager.default.fileExists(atPath: old.path))
            #expect(pruned.entry(for: .business).earlier.isEmpty)
            #expect(pruned.entry(for: .business).current?.id == ContextLayoutIDs.business)
        }
    }
}
