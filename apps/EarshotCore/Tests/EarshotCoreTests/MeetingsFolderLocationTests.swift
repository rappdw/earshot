import Foundation
import Testing
import EarshotCore

struct MeetingsFolderLocationTests {
    private let home = URL(fileURLWithPath: "/Users/alex", isDirectory: true)

    @Test func defaultFolderIsNotesMeetings() {
        #expect(MeetingsFolderLocation.defaultFolder(home: home).path == "/Users/alex/Notes/meetings")
        #expect(MeetingsFolderLocation.defaultRelativePath == "Notes/meetings")
    }

    @Test func panelStartDirectory() {
        let all = MeetingsFolderLocation.panelStartDirectory(home: home) { _ in true }
        #expect(all.path == "/Users/alex/Notes/meetings")
        let notes = MeetingsFolderLocation.panelStartDirectory(home: home) { $0.lastPathComponent == "Notes" }
        #expect(notes.path == "/Users/alex/Notes")
        let none = MeetingsFolderLocation.panelStartDirectory(home: home) { _ in false }
        #expect(none.path == "/Users/alex")
    }

    @Test func displayPathAbbreviatesHome() {
        func shown(_ path: String) -> String {
            MeetingsFolderLocation.displayPath(URL(fileURLWithPath: path, isDirectory: true), home: home)
        }
        #expect(shown("/Users/alex/Notes/meetings") == "~/Notes/meetings")
        #expect(shown("/Users/alexander/x") == "/Users/alexander/x")
        #expect(shown("/Users/alex") == "~")
        #expect(shown("/Volumes/Disk/meetings") == "/Volumes/Disk/meetings")
    }

    @Test func folderStatus() {
        let bookmark = Data([1])
        func status(_ platform: AppPlatform, _ b: Data?, _ r: BookmarkResolution?) -> MeetingsFolderStatus {
            MeetingsFolderStatus.from(platform: platform, bookmark: b, resolution: r)
        }
        #expect(status(.iPhone, nil, nil) == .notNeeded)
        #expect(status(.iPhone, bookmark, .failed) == .notNeeded)
        #expect(status(.mac, nil, nil) == .notChosen)
        #expect(status(.mac, nil, .resolved(isStale: false, accessGranted: true)) == .notChosen)
        #expect(status(.mac, bookmark, .failed) == .unavailable)
        #expect(status(.mac, bookmark, nil) == .unavailable)
        #expect(status(.mac, bookmark, .resolved(isStale: false, accessGranted: false)) == .unavailable)
        #expect(status(.mac, bookmark, .resolved(isStale: false, accessGranted: true)) == .available)
        #expect(status(.mac, bookmark, .resolved(isStale: true, accessGranted: true)) == .available)
    }

    @Test func needsBookmarkRefresh() {
        #expect(MeetingsFolderLocation.needsBookmarkRefresh(.resolved(isStale: true, accessGranted: true)))
        #expect(!MeetingsFolderLocation.needsBookmarkRefresh(.resolved(isStale: false, accessGranted: true)))
        #expect(!MeetingsFolderLocation.needsBookmarkRefresh(.resolved(isStale: true, accessGranted: false)))
        #expect(!MeetingsFolderLocation.needsBookmarkRefresh(.failed))
    }

    @Test func trashIsNotAMeetingsFolder() {
        #expect(MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Users/alex/.Trash/meetings")))
        #expect(MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Volumes/X/.Trashes/501/meetings")))
        #expect(MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Users/alex/.Trash")))
        #expect(!MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Users/alex/Notes/meetings")))
        #expect(!MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Users/alex/Trash/meetings")))
        #expect(!MeetingsFolderLocation.isInTrash(URL(fileURLWithPath: "/Users/alex/My.Trash/meetings")))
    }
}
