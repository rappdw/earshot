import Foundation
import Testing
import EarshotCore

struct LibraryChangesTests {
    private let root = URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true)
    private let base = "/Users/alex/Notes/meetings"

    private func changes(_ paths: [String], flags: LibraryEventFlags = []) -> LibraryChanges {
        LibraryChanges.from(paths.map { LibraryEvent(path: $0, flags: flags) }, root: root)
    }

    @Test func eventInMeetingFolderNamesItsKey() {
        let c = changes([base + "/2026-11-28_090000_x"])
        #expect(c == LibraryChanges(listChanged: true, meetings: ["2026-11-28_090000_x"]))
    }

    @Test func eventInContextMeetingNamesContextKey() {
        let c = changes([base + "/business/2026-11-28_090000_x", base + "/personal/m2"])
        #expect(c.meetings == ["business/2026-11-28_090000_x", "personal/m2"])
        #expect(c.listChanged)
        #expect(!c.everything)
        #expect(!c.rootChanged)
    }

    @Test func eventInContextFolderChangesTheList() {
        #expect(changes([base + "/business"]) == LibraryChanges(listChanged: true))
        #expect(changes([base + "/personal"]) == LibraryChanges(listChanged: true))
    }

    @Test func eventAtRootChangesTheList() {
        #expect(changes([base]) == LibraryChanges(listChanged: true))
    }

    @Test func deeperPathMapsToItsMeeting() {
        #expect(changes([base + "/m1/sub/deep"]).meetings == ["m1"])
        #expect(changes([base + "/business/m1/sub/deep"]).meetings == ["business/m1"])
    }

    @Test func hiddenRootEntryIgnored() {
        #expect(changes([base + "/.deleting-ABC", base + "/.earshot-incoming-x/far.flac"]).isEmpty)
    }

    @Test func hiddenContextEntryIgnored() {
        #expect(changes([base + "/business/.deleting-ABC", base + "/personal/.hidden/x"]).isEmpty)
    }

    @Test func trailingSlashIgnored() {
        #expect(changes([base + "/"]) == LibraryChanges(listChanged: true))
        #expect(changes([base + "/m1/"]) == LibraryChanges(listChanged: true, meetings: ["m1"]))
        #expect(changes([base + "/business/"]) == LibraryChanges(listChanged: true))
    }

    @Test func pathOutsideRootReloadsEverything() {
        #expect(changes(["/Users/alex/Notes/other/m1"]).everything)
        #expect(changes(["/Users/alex/Notes"]).everything)
        #expect(changes(["/Users/alex/Notes/meetings-old/m1"]).everything)
    }

    @Test func mustScanSubDirsReloadsEverything() {
        let c = changes([base + "/m1"], flags: .mustScanSubDirs)
        #expect(c == LibraryChanges(everything: true))
    }

    @Test func droppedEventsReloadEverything() {
        let c = changes([base + "/m1"], flags: .eventsDropped)
        #expect(c == LibraryChanges(everything: true))
    }

    @Test func rootChangedAsksForTheFolderAgain() {
        let c = changes([base], flags: .rootChanged)
        #expect(c == LibraryChanges(rootChanged: true, everything: true))
        #expect(c.rootChanged)
    }

    @Test func eventsMerge() {
        let events = [LibraryEvent(path: base + "/m1"), LibraryEvent(path: base + "/business/m2"),
                      LibraryEvent(path: base + "/.hidden"), LibraryEvent(path: "/elsewhere")]
        let c = LibraryChanges.from(events, root: root)
        #expect(c == LibraryChanges(everything: true, listChanged: true, meetings: ["m1", "business/m2"]))
        #expect(LibraryChanges.from([], root: root) == LibraryChanges.none)
        #expect(LibraryChanges.none.isEmpty)
    }

    @Test func affectsSelectedKey() {
        let one = LibraryChanges(listChanged: true, meetings: ["business/m1"])
        #expect(one.affects(key: "business/m1"))
        #expect(!one.affects(key: "m1"))
        #expect(LibraryChanges(everything: true).affects(key: "anything"))
        #expect(!LibraryChanges.none.affects(key: "m1"))
    }

    @Test func rootGivenWithTrailingSlashOrDots() {
        let odd = URL(fileURLWithPath: "/Users/alex/./Notes/meetings/")
        let c = LibraryChanges.from([LibraryEvent(path: base + "/m1")], root: odd)
        #expect(c.meetings == ["m1"])
    }
}
