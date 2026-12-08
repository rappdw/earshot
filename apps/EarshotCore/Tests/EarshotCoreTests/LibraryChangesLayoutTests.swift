import Foundation
import Testing
import EarshotCore

struct LibraryChangesLayoutTests {
    private let root = URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true)
    private let base = "/Users/alex/Notes/meetings"
    private let work = URL(fileURLWithPath: "/Users/alex/Work/Meetings", isDirectory: true)
    private let archive = URL(fileURLWithPath: "/Volumes/Archive/meetings", isDirectory: true)
    private let businessID = ContextLayoutIDs.business

    private func layout() -> MeetingsLayout {
        MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business,
                           current: .chosen(ChosenFolder(id: businessID, url: work, displayPath: "~/Work/Meetings")),
                           earlier: [ChosenFolder(id: ContextLayoutIDs.other, url: archive, displayPath: "/x")])])
    }

    private func changes(_ paths: [String], layout: MeetingsLayout? = nil, flags: LibraryEventFlags = []) -> LibraryChanges {
        LibraryChanges.from(paths.map { LibraryEvent(path: $0, flags: flags) }, locations: (layout ?? self.layout()).locations)
    }

    @Test func eventInAChosenFolderMeetingGivesItsKey() {
        let c = changes(["/Users/alex/Work/Meetings/2026-11-28_090000_x", "/Volumes/Archive/meetings/m2/deep/file"])
        #expect(c.meetings == ["business@\(businessID)/2026-11-28_090000_x",
                               "business@\(ContextLayoutIDs.other)/m2"])
        #expect(c.listChanged)
        #expect(!c.everything)
        #expect(c.affects(key: "business@\(businessID)/2026-11-28_090000_x"))
        #expect(!c.affects(key: "business/2026-11-28_090000_x"))
    }

    @Test func eventOnAChosenFolderItselfReloadsTheList() {
        #expect(changes(["/Users/alex/Work/Meetings"]) == LibraryChanges(listChanged: true))
        #expect(changes(["/Volumes/Archive/meetings"]) == LibraryChanges(listChanged: true))
    }

    @Test func hiddenNamesInChosenFoldersAreIgnored() {
        #expect(changes(["/Users/alex/Work/Meetings/.earshot-incoming-x", "/Volumes/Archive/meetings/.DS_Store"]).isEmpty)
    }

    @Test func longestLocationWins() {
        // The standard business/ folder is inside the meetings folder: its meetings are keyed "business/".
        let c = changes([base + "/business/m1", base + "/m2", base + "/personal"])
        #expect(c.meetings == ["business/m1", "m2"])
        // A location inside another location's path wins over it (the rules keep this from happening
        // on disk, but the matching does not depend on them).
        let nested = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .personal, current: .chosen(ChosenFolder(
                id: ContextLayoutIDs.personal, url: root.appendingPathComponent("business/archive", isDirectory: true),
                displayPath: "x")))])
        #expect(changes([base + "/business/archive/m3", base + "/business/m4"], layout: nested).meetings
                == ["personal@\(ContextLayoutIDs.personal)/m3", "business/m4"])
    }

    @Test func standardLocationsMatchTheRootRule() {
        let paths = [base + "/2026-11-28_090000_x", base + "/business/2026-11-28_090000_x", base + "/personal/m2",
                     base + "/business", base + "/personal", base, base + "/.hidden", base + "/business/.hidden",
                     base + "/m1/sub/deep", base + "/business/m1/sub/deep", "/elsewhere/x", base + "/../meetings/y"]
        for path in paths {
            let events = [LibraryEvent(path: path)]
            #expect(LibraryChanges.from(events, locations: MeetingsLayout.standard(root).locations)
                    == LibraryChanges.from(events, root: root), "same as the root form")
        }
        // The root form itself keeps the old answers.
        #expect(LibraryChanges.from([LibraryEvent(path: base + "/business/m1")], root: root).meetings == ["business/m1"])
        #expect(LibraryChanges.from([LibraryEvent(path: base + "/business")], root: root)
                == LibraryChanges(listChanged: true))
    }

    @Test func pathOutsideEveryLocationReloadsEverything() {
        #expect(changes(["/Users/alex/Other/x"]) == LibraryChanges(everything: true))
        #expect(changes(["/Users/alex/Work/Meetings-2/x"]) == LibraryChanges(everything: true))
    }

    @Test func flagsBehaveAsBefore() {
        let root = changes(["/Users/alex/Work/Meetings"], flags: .rootChanged)
        #expect(root.rootChanged && root.everything)
        #expect(changes(["/Users/alex/Work/Meetings/x"], flags: .mustScanSubDirs) == LibraryChanges(everything: true))
        #expect(changes(["/Users/alex/Work/Meetings/x"], flags: .eventsDropped) == LibraryChanges(everything: true))
    }
}
