import Foundation
import Testing
import EarshotCore

struct ContextFolderTextTests {
    private let home = URL(fileURLWithPath: "/Users/alex", isDirectory: true)
    private let root = URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true)
    private let work = URL(fileURLWithPath: "/Users/alex/Work/Meetings", isDirectory: true)

    private func chosen(_ id: String, _ url: URL?, _ path: String) -> ChosenFolder {
        ChosenFolder(id: id, url: url, displayPath: path)
    }

    @Test func rowsShowStandardDefaults() {
        let rows = ContextFolderRows.rows(layout: .standard(root), home: home)
        #expect(rows == [
            ContextFolderRow(context: .business, title: "Business folder", path: "~/Notes/meetings/business", isMissing: false),
            ContextFolderRow(context: .personal, title: "Personal folder", path: "~/Notes/meetings/personal", isMissing: false)])
    }

    @Test func rowsShowTheChosenFolderAndFlagAMissingOne() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen("0123456789ab", work, "~/stale"))),
            ContextFolders(context: .personal, current: .chosen(chosen("ba9876543210", nil, "/Volumes/Drive/personal")))])
        let rows = ContextFolderRows.rows(layout: layout, home: home)
        #expect(rows[0].path == "~/Work/Meetings")
        #expect(!rows[0].isMissing)
        #expect(rows[1].path == "/Volumes/Drive/personal")
        #expect(rows[1].isMissing)
    }

    @Test func unreachableEarlierGivesOneLineEach() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen("0123456789ab", nil, "~/Gone")),
                           earlier: [chosen("111111111111", nil, "~/Old"), chosen("222222222222", work, "~/Here")]),
            ContextFolders(context: .personal, earlier: [chosen("333333333333", nil, "/Volumes/Drive")])])
        let lines = ContextFolderRows.unreachableEarlier(layout: layout)
        #expect(lines == [
            UnreachableFolderRow(id: "111111111111", text: "Earlier Business folder ~/Old cannot be found."),
            UnreachableFolderRow(id: "333333333333", text: "Earlier Personal folder /Volumes/Drive cannot be found.")])
        #expect(ContextFolderRows.unreachableEarlier(layout: .standard(root)).isEmpty)
    }

    @Test func libraryLineForAnUnreachableCurrent() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen("0123456789ab", nil, "~/Work/Meetings"))),
            ContextFolders(context: .personal, current: .chosen(chosen("ba9876543210", nil, "/Volumes/Drive/personal")))])
        #expect(ContextFolderNotice.libraryLines(layout: layout) == [
            "The Business folder (~/Work/Meetings) cannot be found. Reconnect its disk, or choose the folder again in Settings. Recording to Business is off until then.",
            "The Personal folder (/Volumes/Drive/personal) cannot be found. Reconnect its disk, or choose the folder again in Settings. Recording to Personal is off until then."])
        #expect(ContextFolderNotice.libraryLines(layout: .standard(root)).isEmpty)
        // An unreachable earlier folder is not a library line.
        let earlier = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, earlier: [chosen("111111111111", nil, "~/Old")])])
        #expect(ContextFolderNotice.libraryLines(layout: earlier).isEmpty)
    }

    @Test func recordLineOnlyForTheSelectedDestination() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen("0123456789ab", nil, "~/Work/Meetings")))])
        #expect(ContextFolderNotice.recordLine(layout: layout, destination: .context(.business))
                == "The Business folder (~/Work/Meetings) cannot be found. Choose another place in Save to, or reconnect the disk.")
        #expect(ContextFolderNotice.recordLine(layout: layout, destination: .context(.personal)) == nil)
        #expect(ContextFolderNotice.recordLine(layout: layout, destination: .meetingsFolder) == nil)
        #expect(ContextFolderNotice.recordLine(layout: .standard(root), destination: .context(.business)) == nil)
    }

    @Test func noTextHasAnEmDash() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen("0123456789ab", nil, "~/Work")),
                           earlier: [chosen("111111111111", nil, "~/Old")])])
        let texts = ContextFolderNotice.libraryLines(layout: layout)
            + ContextFolderRows.unreachableEarlier(layout: layout).map(\.text)
            + [ContextFolderNotice.recordLine(layout: layout, destination: .context(.business)) ?? "",
               ContextFolderNotice.waitingForContextFolder,
               MacRecordingStartError.contextFolderUnavailable(.business).message,
               MacMeetingMoveError.destinationUnavailable.message,
               MacBundleImportFailure.folderUnavailable(.personal).message]
        for text in texts {
            #expect(!text.isEmpty)
            #expect(!text.contains("\u{2014}"))
        }
    }
}
