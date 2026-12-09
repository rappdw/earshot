import Foundation
import Testing
import EarshotCore

struct MacMeetingsLocationLayoutTests {
    private typealias F = LibraryFixtures
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    private func chosen(_ id: String, _ url: URL?) -> ChosenFolder { ChosenFolder(id: id, url: url, displayPath: "~/x") }

    @Test func parseKeyAcceptsChosenLocations() {
        let parsed = MacMeetingsLocation.parseKey("business@\(businessID)/2026-11-28_090000_x")
        #expect(parsed == MacMeetingKey(locationKey: "business@\(businessID)", context: .business,
                                        name: "2026-11-28_090000_x"))
        #expect(MacMeetingsLocation.parseKey("personal@\(personalID)/a b")?.context == .personal)
        #expect(MacMeetingsLocation.parseKey("business/x") == MacMeetingKey(locationKey: "business", context: .business, name: "x"))
        #expect(MacMeetingsLocation.parseKey("x") == MacMeetingKey(locationKey: nil, context: nil, name: "x"))
        let pair = MacMeetingsLocation.parse("personal@\(personalID)/x")
        #expect(pair?.context == .personal)
        #expect(pair?.name == "x")
        #expect(MacMeetingsLocation.key(folderName: "x", locationKey: "business@\(businessID)") == "business@\(businessID)/x")
        #expect(MacMeetingsLocation.locationKey(context: .personal, chosenID: personalID) == "personal@\(personalID)")
    }

    @Test func parseKeyRefusesBadIDsAndPrefixes() {
        let refused = ["business@/x", "business@XYZ/x", "business@0123456789AB/x", "business@0123456789a/x",
                       "business@0123456789abc/x", "business@0123456789ab/",
                       "business@0123456789ab/.x", "business@0123456789ab/a/b", "other@0123456789ab/x",
                       "Business@0123456789ab/x", "business@0123456789ab\u{0}/x", "business@0123456789ab/x\u{0}",
                       "business@0123456789ab@0123456789ab/x", "business@@0123456789ab/x", "@0123456789ab/x",
                       "business @0123456789ab/x", "business@0123456789ab /x", "business@0123456789gh/x",
                       "business@0123456789ab/business@0123456789ab/x"]
        for key in refused { #expect(MacMeetingsLocation.parseKey(key) == nil, "refused key") }
        // With no "/" the key is a plain folder name of the meetings folder, '@' or not.
        for name in ["business@0123456789ab", "personal@", "a@b"] {
            #expect(MacMeetingsLocation.parseKey(name) == MacMeetingKey(locationKey: nil, context: nil, name: name))
        }
        for key in ["Business/x", "other/x", "a/b", "business/a/b", "business", "personal", "", "/x", "x/"] {
            #expect(MacMeetingsLocation.parseKey(key) == nil)
        }
        #expect(MacMeetingsLocation.isChosenID("0123456789ab"))
        #expect(!MacMeetingsLocation.isChosenID("0123456789AB"))
        #expect(!MacMeetingsLocation.isChosenID("0123456789a"))
        #expect(!MacMeetingsLocation.isChosenID(""))
    }

    @Test func parseKeyAgreesWithTheOldParserOnEveryOldKey() {
        for key in ["x", "business/x", "personal/a b", "business/business", "2026-11-28_090000_x"] {
            let new = MacMeetingsLocation.parse(key)
            #expect(new != nil)
            #expect(new?.name == (key.contains("/") ? String(key.split(separator: "/", maxSplits: 1)[1]) : key))
        }
    }

    @Test func folderForEachKeyIsItsOwn() throws {
        try F.withDirectory { base in
            let meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            let standard = meetings.appendingPathComponent("business", isDirectory: true)
            let work = base.appendingPathComponent("Work", isDirectory: true)
            let archive = base.appendingPathComponent("Archive", isDirectory: true)
            for parent in [standard, work, archive] {
                try FileManager.default.createDirectory(at: parent.appendingPathComponent("same", isDirectory: true),
                                                        withIntermediateDirectories: true)
            }
            let layout = MeetingsLayout(meetingsFolder: meetings, contexts: [
                ContextFolders(context: .business, current: .chosen(chosen(businessID, work)),
                               earlier: [chosen(ContextLayoutIDs.other, archive)])])
            func url(_ key: String) -> URL? {
                MacMeetingsLocation.folder(key: key, in: layout)?.url.standardizedFileURL
            }
            #expect(url("business/same") == standard.appendingPathComponent("same").standardizedFileURL)
            #expect(url("business@\(businessID)/same") == work.appendingPathComponent("same").standardizedFileURL)
            #expect(url("business@\(ContextLayoutIDs.other)/same") == archive.appendingPathComponent("same").standardizedFileURL)
            // A chosen id the layout does not hold, or that is not this context's, gives nil.
            #expect(url("business@111111111111/same") == nil)
            #expect(url("personal@\(businessID)/same") == nil)
            #expect(url("same") == nil)
            // The root forms still mean the standard layout.
            #expect(MacMeetingsLocation.folder(key: "business/same", in: meetings)?.url.standardizedFileURL
                    == standard.appendingPathComponent("same").standardizedFileURL)
            #expect(MacMeetingsLocation.folder(key: "business@\(businessID)/same", in: meetings) == nil)
        }
    }

    @Test func anUnreachableChosenFolderGivesNil() throws {
        try F.withDirectory { base in
            let work = base.appendingPathComponent("Work", isDirectory: true)
            try FileManager.default.createDirectory(at: work.appendingPathComponent("x"), withIntermediateDirectories: true)
            let layout = MeetingsLayout(meetingsFolder: base, contexts: [
                ContextFolders(context: .business, current: .chosen(chosen(businessID, nil)))])
            #expect(MacMeetingsLocation.folder(key: "business@\(businessID)/x", in: layout) == nil)
        }
    }

    @Test func chosenKeysSurviveAFolderChange() throws {
        try F.withDirectory { base in
            let meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            let work = base.appendingPathComponent("Work", isDirectory: true)
            let next = base.appendingPathComponent("Next", isDirectory: true)
            for url in [meetings, work, next] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_x")
            let a = StoredContextFolder(id: businessID, bookmark: Data([1]), path: "~/Work")
            let b = StoredContextFolder(id: personalID, bookmark: Data([2]), path: "~/Next")
            func keys(_ list: ContextFolderList) throws -> [String] {
                let layout = list.layout(meetingsFolder: meetings, resolved: [businessID: work, personalID: next])
                return try MeetingLibrary(layout: layout, timeZone: TimeZone(identifier: "UTC")!).scan().entries
                    .map { MacMeetingsLocation.key(for: $0) }
            }
            let before = ContextFolderList.empty.choosing(a, for: .business)
            let after = before.choosing(b, for: .business)
            let standardAgain = after.settingStandard(for: .business)
            let reselected = standardAgain.reselecting(earlierID: businessID, for: .business)
            let expected = ["business@\(businessID)/2026-11-21_100000_x"]
            #expect(try keys(before) == expected)
            #expect(try keys(after) == expected)
            #expect(try keys(standardAgain) == expected)
            #expect(try keys(reselected) == expected)
        }
    }

    @Test func transcriptionItemKeyEqualsLocationKey() throws {
        try F.withDirectory { base in
            let work = base.appendingPathComponent("Work", isDirectory: true)
            let meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: meetings.appendingPathComponent("business"), withIntermediateDirectories: true)
            try MacLibraryFixtures.markdownOnlyMeeting(in: work, name: "2026-11-21_100000_x")
            try MacLibraryFixtures.markdownOnlyMeeting(in: meetings.appendingPathComponent("business"), name: "2026-11-21_100000_y")
            try MacLibraryFixtures.markdownOnlyMeeting(in: meetings, name: "2026-11-21_100000_z")
            let layout = MeetingsLayout(meetingsFolder: meetings, contexts: [
                ContextFolders(context: .business, current: .chosen(chosen(businessID, work)))])
            let scan = try MeetingLibrary(layout: layout, timeZone: TimeZone(identifier: "UTC")!).scan()
            #expect(scan.entries.count == 3)
            for entry in scan.entries {
                #expect(MacTranscriptionItem.key(for: entry) == MacMeetingsLocation.key(for: entry))
            }
            #expect(Set(scan.entries.map { MacTranscriptionItem.key(for: $0) }) == [
                "business@\(businessID)/2026-11-21_100000_x", "business/2026-11-21_100000_y", "2026-11-21_100000_z"])
        }
    }

    @Test func sweepDeletionLeftoversReachesEveryLocation() throws {
        try F.withDirectory { base in
            let meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            let work = base.appendingPathComponent("Work", isDirectory: true)
            let archive = base.appendingPathComponent("Archive", isDirectory: true)
            let locations = [meetings, meetings.appendingPathComponent("business"), work, archive]
            for url in locations { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            let layout = MeetingsLayout(meetingsFolder: meetings, contexts: [
                ContextFolders(context: .business, current: .chosen(chosen(businessID, work)),
                               earlier: [chosen(ContextLayoutIDs.other, archive)])])
            let leftover = MeetingDeletion.leftoverPrefix + "abc"
            for url in locations {
                try FileManager.default.createDirectory(at: url.appendingPathComponent(leftover, isDirectory: true),
                                                        withIntermediateDirectories: true)
            }
            MacMeetingsLocation.sweepDeletionLeftovers(in: layout)
            for url in locations {
                #expect(!FileManager.default.fileExists(atPath: url.appendingPathComponent(leftover).path))
            }
        }
    }
}
