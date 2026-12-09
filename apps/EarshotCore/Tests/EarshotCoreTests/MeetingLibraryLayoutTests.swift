import Foundation
import Testing
import EarshotCore

struct MeetingLibraryLayoutTests {
    private typealias F = LibraryFixtures
    private let utc = TimeZone(identifier: "UTC")!
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    private func chosen(_ id: String, _ url: URL?) -> ChosenFolder { ChosenFolder(id: id, url: url, displayPath: "~/x") }

    @discardableResult
    private func dir(_ base: URL, _ name: String) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func layout(_ base: URL, business: ChosenFolder? = nil, earlier: [ChosenFolder] = [],
                        personal: ChosenFolder? = nil) -> MeetingsLayout {
        MeetingsLayout(meetingsFolder: base.appendingPathComponent("Meetings", isDirectory: true), contexts: [
            ContextFolders(context: .business, current: business.map { .chosen($0) } ?? .standard, earlier: earlier),
            ContextFolders(context: .personal, current: personal.map { .chosen($0) } ?? .standard)])
    }

    @Test func scanListsEarlierFolderMeetingsUnderTheirContext() throws {
        try F.withDirectory { base in
            let meetings = try dir(base, "Meetings")
            let standard = try dir(meetings, "business")
            let work = try dir(base, "Work")
            let archive = try dir(base, "Archive")
            try MacLibraryFixtures.markdownOnlyMeeting(in: standard, name: "2026-11-21_100000_std")
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-22_100000_cur")
            try MacLibraryFixtures.markdownOnlyMeeting(in: archive, name: "2026-11-23_100000_old")
            try MacLibraryFixtures.markdownOnlyMeeting(in: meetings, name: "2026-11-24_100000_top")
            let l = layout(base, business: chosen(businessID, work), earlier: [chosen(ContextLayoutIDs.other, archive)])
            let scan = try MeetingLibrary(layout: l, timeZone: utc).scan()
            let byName = Dictionary(uniqueKeysWithValues: scan.entries.map { ($0.folder.name, $0) })
            #expect(byName.count == 4)
            #expect(byName["2026-11-21_100000_std"]?.context == .business)
            #expect(byName["2026-11-22_100000_cur"]?.context == .business)
            #expect(byName["2026-11-23_100000_old"]?.context == .business)
            #expect(byName["2026-11-24_100000_top"]?.context == nil)
            #expect(Set(scan.entries.map { MacMeetingsLocation.key(for: $0) }) == [
                "business/2026-11-21_100000_std", "business@\(businessID)/2026-11-22_100000_cur",
                "business@\(ContextLayoutIDs.other)/2026-11-23_100000_old", "2026-11-24_100000_top"])
            #expect(byName["2026-11-22_100000_cur"]?.locationKey == "business@\(businessID)")
            #expect(byName["2026-11-24_100000_top"]?.locationKey == nil)
        }
    }

    @Test func standardLayoutScansLikeTheRoots() throws {
        try F.withDirectory { base in
            let meetings = try dir(base, "Meetings")
            try MacLibraryFixtures.markdownOnlyMeeting(in: try dir(meetings, "business"), name: "2026-11-21_100000_b")
            try MacLibraryFixtures.markdownOnlyMeeting(in: try dir(meetings, "personal"), name: "2026-11-22_100000_p")
            try MacLibraryFixtures.markdownOnlyMeeting(in: meetings, name: "2026-11-23_100000_r")
            let old = try MeetingLibrary(roots: [MeetingsRoot(url: meetings)], timeZone: utc).scan()
            let new = try MeetingLibrary(layout: .standard(meetings), timeZone: utc).scan()
            #expect(new == old)
            #expect(new.listedCounts == ["": 1, "business": 1, "personal": 1])
        }
    }

    @Test func listedCountsCountEachLocation() throws {
        try F.withDirectory { base in
            let meetings = try dir(base, "Meetings")
            try dir(meetings, "business")
            try dir(meetings, "personal")
            let work = try dir(base, "Work")
            let empty = try dir(base, "Empty")
            let archive = try dir(base, "Archive")
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-22_100000_a")
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-22_110000_b")
            try MacLibraryFixtures.markdownOnlyMeeting(in: archive, name: "2026-11-23_100000_c")
            // A folder that is not a meeting counts for nothing.
            try dir(empty, "not-a-meeting")
            let l = layout(base, business: chosen(businessID, work),
                           earlier: [chosen("111111111111", empty), chosen("222222222222", archive)])
            let scan = try MeetingLibrary(layout: l, timeZone: utc).scan()
            #expect(scan.listedCounts == [
                "": 0, "business": 0, "personal": 0, "business@\(businessID)": 2,
                "business@111111111111": 0, "business@222222222222": 1])
            #expect(l.emptyEarlierIDs(in: scan) == ["111111111111"])
        }
    }

    @Test func unreachableChosenFolderIsNotScannedNorAProblem() throws {
        try F.withDirectory { base in
            let meetings = try dir(base, "Meetings")
            let l = layout(base, business: chosen(businessID, nil), earlier: [chosen("111111111111", nil)])
            let scan = try MeetingLibrary(layout: l, timeZone: utc).scan()
            #expect(scan.problems.isEmpty)
            // Only the meetings folder exists: the standard folders are missing and not listed.
            #expect(scan.listedCounts.keys.sorted() == [""])
            #expect(l.emptyEarlierIDs(in: scan).isEmpty)
            _ = meetings
        }
    }

    @Test func missingChosenFolderAtScanTimeIsSkippedSilently() throws {
        try F.withDirectory { base in
            _ = try dir(base, "Meetings")
            // Resolved, then unplugged before the scan: the folder has a URL but no directory.
            let gone = base.appendingPathComponent("Unplugged", isDirectory: true)
            let l = layout(base, business: chosen(businessID, gone), earlier: [chosen("111111111111", gone.appendingPathComponent("x"))])
            let scan = try MeetingLibrary(layout: l, timeZone: utc).scan()
            #expect(scan.problems.isEmpty)
            // Never listed, so never counted as empty and never dropped.
            #expect(scan.listedCounts["business@\(businessID)"] == nil)
            #expect(l.emptyEarlierIDs(in: scan).isEmpty)
        }
    }

    @Test func sameNameInTwoFoldersBothListedWithDistinctKeys() throws {
        try F.withDirectory { base in
            let meetings = try dir(base, "Meetings")
            let work = try dir(base, "Work")
            try MacLibraryFixtures.markdownOnlyMeeting(in: try dir(meetings, "business"), name: "2026-11-21_100000_same")
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_same")
            let l = layout(base, business: chosen(businessID, work))
            let scan = try MeetingLibrary(layout: l, timeZone: utc).scan()
            #expect(scan.entries.count == 2)
            let keys = Set(scan.entries.map { MacMeetingsLocation.key(for: $0) })
            #expect(keys == ["business/2026-11-21_100000_same", "business@\(businessID)/2026-11-21_100000_same"])
            #expect(Set(scan.entries.map(\.id)).count == 2)
        }
    }

    @Test func entryForAFolderTakesTheLocationKey() throws {
        try F.withDirectory { base in
            let work = try dir(base, "Work")
            let url = try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_x")
            let library = MeetingLibrary(layout: layout(base), timeZone: utc)
            #expect(library.entry(for: url, context: .business).0?.locationKey == "business")
            #expect(library.entry(for: url, context: .business, locationKey: "business@\(businessID)").0?.locationKey
                    == "business@\(businessID)")
            #expect(library.entry(for: url, context: nil).0?.locationKey == nil)
        }
    }

    @Test func locationKeyDefaultsFollowTheContext() {
        let url = URL(fileURLWithPath: "/x")
        #expect(LibraryLocation(url: url, context: .business, isRoot: false).locationKey == "business")
        #expect(LibraryLocation(url: url, context: nil, isRoot: true).locationKey == nil)
        #expect(LibraryLocation(url: url, context: nil, isRoot: true).id == "")
        #expect(LibraryLocation(url: url, context: .personal, isRoot: false, locationKey: "personal@\(personalID)").id
                == "personal@\(personalID)")
    }

    @Test func aMeetingInAChosenFolderCannotBeSeenTwice() throws {
        try F.withDirectory { base in
            _ = try dir(base, "Meetings")
            let work = try dir(base, "Work")
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_x")
            // The same folder as current and as earlier, and through a link: one entry.
            let link = base.appendingPathComponent("WorkLink", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: work)
            let l = layout(base, business: chosen(businessID, work), earlier: [chosen("111111111111", work)])
            #expect(try MeetingLibrary(layout: l, timeZone: utc).scan().entries.count == 1)
        }
    }
}
