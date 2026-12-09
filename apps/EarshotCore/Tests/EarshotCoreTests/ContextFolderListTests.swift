import Foundation
import Testing
import EarshotCore

struct ContextFolderListTests {
    private let root = URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true)

    private func folder(_ id: String, _ path: String = "~/x", bytes: [UInt8] = [1, 2, 3]) -> StoredContextFolder {
        StoredContextFolder(id: id, bookmark: Data(bytes), path: path)
    }

    private let a = "0123456789ab"
    private let b = "ba9876543210"
    private let c = "00ff00ff00ff"

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    // MARK: Standard layout

    @Test func absentPreferenceIsEmptyAndGivesTheStandardLayout() {
        let list = ContextFolderList.decode(nil)
        #expect(list == .empty)
        #expect(list.entries.isEmpty)
        #expect(list.layout(meetingsFolder: root, resolved: [:]).isStandard)
        #expect(list.layout(meetingsFolder: root, resolved: [:]) == .standard(root))
        #expect(list.allIDs.isEmpty)
    }

    @Test func emptyListEncodesNothingUntilAChoice() {
        // Reading never creates a list, and the empty one holds no folder. The
        // preference is written only by an operation that changes the list.
        let list = ContextFolderList.decode(Data())
        #expect(list == .empty)
        #expect(text(ContextFolderList.empty.encoded()) == #"{"contexts":[],"schema":1}"#)
        #expect(ContextFolderList.empty.layout(meetingsFolder: root, resolved: [:]).isStandard)
        #expect(ContextFolderList.empty.removing(earlierID: a) == .empty)
        #expect(ContextFolderList.empty.pruning(emptyEarlierIDs: [a]) == .empty)
    }

    // MARK: Shape

    @Test func encodesTheDocumentedShape() {
        let list = ContextFolderList.empty
            .choosing(folder(a, "~/Work/Meetings", bytes: [1, 2, 3]), for: .business)
            .choosing(folder(b, "/Volumes/Archive/meetings", bytes: [4, 5]), for: .business)
            .settingStandard(for: .personal)
        // business: a became earlier when b was chosen; personal has an empty entry.
        let expected = "{\"contexts\":["
            + "{\"current\":{\"bookmark\":\"BAU=\",\"id\":\"ba9876543210\",\"path\":\"/Volumes/Archive/meetings\"},"
            + "\"earlier\":[{\"bookmark\":\"AQID\",\"id\":\"0123456789ab\",\"path\":\"~/Work/Meetings\"}],"
            + "\"name\":\"business\"},"
            + "{\"earlier\":[],\"name\":\"personal\"}],\"schema\":1}"
        #expect(text(list.encoded()) == expected)
        // The shape reads back as the same list.
        #expect(ContextFolderList.decode(Data(expected.utf8)) == list)
    }

    @Test func roundTrips() {
        let list = ContextFolderList.empty
            .choosing(folder(a), for: .business)
            .choosing(folder(b), for: .business)
            .choosing(folder(c, "~/Drive"), for: .personal)
        let again = ContextFolderList.decode(list.encoded())
        #expect(again == list)
        #expect(again.encoded() == list.encoded())
        #expect(again.entry(for: .business).current?.id == b)
        #expect(again.entry(for: .business).earlier.map(\.id) == [a])
        #expect(again.entry(for: .personal).current?.path == "~/Drive")
    }

    @Test func slashesInPathsAreNotEscaped() {
        let list = ContextFolderList.empty.choosing(folder(a, "/Volumes/My Drive/a\"b\\c\n"), for: .business)
        let out = text(list.encoded())
        #expect(out.contains(#""path":"/Volumes/My Drive/a\"b\\c\n""#))
        #expect(ContextFolderList.decode(list.encoded()) == list)
    }

    // MARK: Lenient reading

    @Test func unknownContextEntriesSurviveARewrite() {
        let json = #"{"contexts":[{"earlier":[],"name":"clients","note":[1,2.50,true,null]},5,"x","#
            + #"{"current":{"bookmark":"AQID","id":"0123456789ab","path":"~/A"},"earlier":[],"name":"business"}],"schema":1}"#
        let list = ContextFolderList.decode(Data(json.utf8))
        #expect(list.entries.map(\.name) == ["business"])
        let rewritten = text(list.choosing(folder(b), for: .personal).encoded())
        // Known entries first in allCases order, then the unknown ones as read.
        #expect(rewritten == #"{"contexts":[{"current":{"bookmark":"AQID","id":"0123456789ab","path":"~/A"},"earlier":[],"name":"business"},"#
                + #"{"current":{"bookmark":"AQID","id":"ba9876543210","path":"~/x"},"earlier":[],"name":"personal"},"#
                + #"{"earlier":[],"name":"clients","note":[1,2.50,true,null]},5,"x"],"schema":1}"#)
    }

    @Test func badEntriesAreDroppedOthersKept() {
        let json = """
        {"contexts":[{"name":"business",
          "current":{"bookmark":"AQID","id":"NOTHEX","path":"~/A"},
          "earlier":[{"bookmark":"AQID","id":"0123456789ab","path":"~/ok"},
                     {"bookmark":"!!!","id":"ba9876543210","path":"~/badbase64"},
                     {"bookmark":"AQID","id":"00ff00ff00ff","path":7},
                     {"bookmark":"","id":"111111111111","path":"~/empty"},
                     {"bookmark":"AQID","id":"0123456789AB","path":"~/upper"},
                     {"bookmark":"AQID","id":"0123456789a","path":"~/short"},
                     "text",
                     {"bookmark":"AQID","id":"222222222222","path":"~/also ok"}]}],"schema":1}
        """
        let list = ContextFolderList.decode(Data(json.utf8))
        let entry = list.entry(for: .business)
        #expect(entry.current == nil)
        #expect(entry.earlier.map(\.id) == ["0123456789ab", "222222222222"])
        #expect(entry.earlier.map(\.path) == ["~/ok", "~/also ok"])
    }

    @Test func badSchemaReadsEmpty() {
        let entry = #"{"current":{"bookmark":"AQID","id":"0123456789ab","path":"~/A"},"earlier":[],"name":"business"}"#
        for json in ["", "nope", "[]", "null", #"{"contexts":[\#(entry)]}"#, #"{"schema":2,"contexts":[\#(entry)]}"#,
                     #"{"schema":"1","contexts":[\#(entry)]}"#, #"{"schema":1}"#, #"{"schema":1,"contexts":{}}"#,
                     #"{"schema":1.5,"contexts":[\#(entry)]}"#] {
            #expect(ContextFolderList.decode(Data(json.utf8)) == .empty)
        }
        #expect(ContextFolderList.decode(Data(#"{"schema":1,"contexts":[\#(entry)],"future":true}"#.utf8))
                .entry(for: .business).current?.id == a)
    }

    @Test func duplicateIDsKeepTheFirst() {
        let json = """
        {"contexts":[{"name":"business","current":{"bookmark":"AQID","id":"0123456789ab","path":"~/first"},
                      "earlier":[{"bookmark":"AQID","id":"0123456789ab","path":"~/again"}]},
                     {"name":"personal","current":{"bookmark":"AQID","id":"0123456789ab","path":"~/other context"},
                      "earlier":[{"bookmark":"AQID","id":"ba9876543210","path":"~/kept"}]},
                     {"name":"business","current":{"bookmark":"AQID","id":"00ff00ff00ff","path":"~/second entry"},"earlier":[]}],
         "schema":1}
        """
        let list = ContextFolderList.decode(Data(json.utf8))
        #expect(list.entries.map(\.name) == ["business", "personal"])
        #expect(list.entry(for: .business).current?.path == "~/first")
        #expect(list.entry(for: .business).earlier.isEmpty)
        #expect(list.entry(for: .personal).current == nil)
        #expect(list.entry(for: .personal).earlier.map(\.path) == ["~/kept"])
        #expect(list.allIDs == [a, b])
    }

    // MARK: Operations

    @Test func choosingFromStandardAddsNoEarlierEntry() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business)
        #expect(list.entry(for: .business).current?.id == a)
        #expect(list.entry(for: .business).earlier.isEmpty)
        #expect(list.entry(for: .personal).current == nil)
        #expect(list.layout(meetingsFolder: root, resolved: [:]).folders(of: .business).earlier.isEmpty)
    }

    @Test func choosingPutsTheOldChosenCurrentInEarlier() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .business)
            .choosing(folder(c), for: .business)
        #expect(list.entry(for: .business).current?.id == c)
        #expect(list.entry(for: .business).earlier.map(\.id) == [a, b])
        // Another context is untouched.
        #expect(list.entry(for: .personal) == ContextFolderList.Entry(name: "personal"))
    }

    @Test func choosingAnEarlierIDAgainRemovesItFromEarlierFirst() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .business)
            .choosing(folder(a, "~/new path", bytes: [9]), for: .business)
        #expect(list.entry(for: .business).current?.path == "~/new path")
        #expect(list.entry(for: .business).earlier.map(\.id) == [b])
        #expect(list.allIDs == [a, b])
    }

    @Test func reselectingKeepsTheID() {
        let list = ContextFolderList.empty.choosing(folder(a, "~/A"), for: .business)
            .choosing(folder(b, "~/B"), for: .business)
        let back = list.reselecting(earlierID: a, for: .business)
        #expect(back.entry(for: .business).current?.id == a)
        #expect(back.entry(for: .business).current?.path == "~/A")
        #expect(back.entry(for: .business).earlier.map(\.id) == [b])
        // Not an earlier folder of this context: nothing changes.
        #expect(list.reselecting(earlierID: c, for: .business) == list)
        #expect(list.reselecting(earlierID: a, for: .personal) == list)
        // From the standard folder: no old chosen current to keep.
        let fromStandard = list.settingStandard(for: .business).reselecting(earlierID: b, for: .business)
        #expect(fromStandard.entry(for: .business).current?.id == b)
        #expect(fromStandard.entry(for: .business).earlier.map(\.id) == [a])
    }

    @Test func settingStandardPutsTheChosenInEarlier() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).settingStandard(for: .business)
        #expect(list.entry(for: .business).current == nil)
        #expect(list.entry(for: .business).earlier.map(\.id) == [a])
        #expect(list.layout(meetingsFolder: root, resolved: [a: root]).folders(of: .business).current == .standard)
        // Already standard: nothing to keep.
        #expect(list.settingStandard(for: .business).entry(for: .business).earlier.map(\.id) == [a])
    }

    @Test func removingForgetsOnlyThatEarlierID() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .business)
            .choosing(folder(c), for: .personal)
        let removed = list.removing(earlierID: a)
        #expect(removed.entry(for: .business).earlier.isEmpty)
        #expect(removed.entry(for: .business).current?.id == b)
        #expect(removed.entry(for: .personal).current?.id == c)
        // A current id is kept.
        #expect(list.removing(earlierID: b) == list)
        #expect(list.removing(earlierID: c) == list)
        #expect(list.removing(earlierID: "111111111111") == list)
    }

    @Test func pruningDropsOnlyEarlierIDs() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .business)
            .choosing(folder(c), for: .business)
        let pruned = list.pruning(emptyEarlierIDs: [a, "111111111111"])
        #expect(pruned.entry(for: .business).earlier.map(\.id) == [b])
        #expect(pruned.entry(for: .business).current?.id == c)
        #expect(list.pruning(emptyEarlierIDs: []) == list)
    }

    @Test func pruningNeverDropsCurrent() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .personal)
        #expect(list.pruning(emptyEarlierIDs: [a, b]) == list)
    }

    @Test func replacingABookmarkKeepsTheIDAndPlace() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business).choosing(folder(b), for: .business)
        let current = list.replacingBookmark(id: b, bookmark: Data([9, 9]), path: "~/moved")
        #expect(current.entry(for: .business).current == StoredContextFolder(id: b, bookmark: Data([9, 9]), path: "~/moved"))
        #expect(current.entry(for: .business).earlier.map(\.id) == [a])
        let earlier = list.replacingBookmark(id: a, bookmark: Data([7]), path: "~/old")
        #expect(earlier.entry(for: .business).earlier == [StoredContextFolder(id: a, bookmark: Data([7]), path: "~/old")])
        #expect(list.replacingBookmark(id: c, bookmark: Data([1]), path: "x") == list)
    }

    @Test func newIDIsTwelveLowercaseHexNotInTheList() {
        let list = ContextFolderList.empty.choosing(folder(a), for: .business)
        let id = list.newID()
        #expect(MacMeetingsLocation.isChosenID(id))
        #expect(!list.allIDs.contains(id))
        var candidates = ["0123456789AB-ffff", "not hex at all!", "ba98-7654-3210-ffff"]
        let fromText = list.newID(random: { candidates.removeFirst() })
        // The first is taken once lowercased, the second is not hex, the third is used.
        #expect(fromText == "ba9876543210")
        #expect(list.newID(random: { "0123456789ab" }) != a)
    }

    // MARK: Layout

    @Test func layoutResolvesIDsToURLsAndMarksTheRestUnreachable() {
        let work = URL(fileURLWithPath: "/Users/alex/Work", isDirectory: true)
        let list = ContextFolderList.empty.choosing(folder(a, "~/Work"), for: .business)
            .choosing(folder(b, "/Volumes/Gone"), for: .business)
        let layout = list.layout(meetingsFolder: root, resolved: [a: work])
        #expect(layout.folders(of: .business).current == .chosen(ChosenFolder(id: b, url: nil, displayPath: "/Volumes/Gone")))
        #expect(layout.folders(of: .business).earlier == [ChosenFolder(id: a, url: work, displayPath: "~/Work")])
        #expect(layout.folders(of: .personal) == ContextFolders(context: .personal))
        #expect(layout.target(for: .context(.business)) == .unavailable(.business))
    }
}
