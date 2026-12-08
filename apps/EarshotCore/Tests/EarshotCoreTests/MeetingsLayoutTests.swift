import Foundation
import Testing
import EarshotCore

struct MeetingsLayoutTests {
    private let root = URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true)
    private let work = URL(fileURLWithPath: "/Users/alex/Work/Meetings", isDirectory: true)
    private let archive = URL(fileURLWithPath: "/Volumes/Archive/meetings", isDirectory: true)
    private let drive = URL(fileURLWithPath: "/Volumes/Drive/personal", isDirectory: true)
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    private func chosen(_ id: String, _ url: URL?, _ path: String = "~/x") -> ChosenFolder {
        ChosenFolder(id: id, url: url, displayPath: path)
    }

    /// Business chosen with the standard folder and one chosen folder earlier.
    private func chosenLayout() -> MeetingsLayout {
        MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, work)),
                           earlier: [chosen(ContextLayoutIDs.other, archive)]),
            ContextFolders(context: .personal, current: .chosen(chosen(personalID, drive))),
        ])
    }

    // MARK: Default layout

    @Test func standardLayoutHasTheRootsLocations() {
        let layout = MeetingsLayout.standard(root)
        let old = MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: TimeZone(identifier: "UTC")!).locations
        #expect(layout.locations.count == old.count)
        for (new, was) in zip(layout.locations, old) { #expect(new == was) }
        #expect(layout.locations.map(\.locationKey) == [nil, "business", "personal"])
        #expect(layout.locations.map(\.isRoot) == [true, false, false])
        #expect(layout.isStandard)
        #expect(MeetingLibrary(layout: layout, timeZone: TimeZone(identifier: "UTC")!).locations == old)
    }

    @Test func standardLayoutKeysAreTheOldKeys() {
        let layout = MeetingsLayout.standard(root)
        #expect(layout.currentLocationKey(for: .context(.business)) == "business")
        #expect(layout.currentLocationKey(for: .context(.personal)) == "personal")
        #expect(layout.currentLocationKey(for: .meetingsFolder) == nil)
        #expect(MacMeetingsLocation.key(folderName: "x", locationKey: layout.currentLocationKey(for: .context(.business)))
                == MacMeetingsLocation.key(folderName: "x", context: .business))
        #expect(MacMeetingsLocation.key(folderName: "x", locationKey: nil) == "x")
    }

    @Test func standardTargetsAreTheOldFolders() {
        let layout = MeetingsLayout.standard(root)
        #expect(layout.target(for: .context(.business))
                == .folder(root.appendingPathComponent("business", isDirectory: true), locationKey: "business", create: true))
        #expect(layout.target(for: .context(.personal))
                == .folder(root.appendingPathComponent("personal", isDirectory: true), locationKey: "personal", create: true))
        #expect(layout.recordingRefusal(for: .context(.business)) == nil)
    }

    @Test func meetingsFolderTargetIsTheRoot() {
        for layout in [MeetingsLayout.standard(root), chosenLayout()] {
            #expect(layout.target(for: .meetingsFolder) == .folder(root, locationKey: nil, create: false))
        }
    }

    @Test func missingContextsAreFilledAndDuplicatesKeepTheFirst() {
        let first = ContextFolders(context: .personal, current: .chosen(chosen(personalID, drive)))
        let second = ContextFolders(context: .personal, current: .standard)
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [first, second])
        #expect(layout.contexts.map(\.context) == [.business, .personal])
        #expect(layout.folders(of: .business) == ContextFolders(context: .business))
        #expect(layout.folders(of: .personal) == first)
        #expect(!layout.isStandard)
    }

    // MARK: Locations

    @Test func locationsListStandardThenChosenCurrentThenEarlier() {
        let layout = chosenLayout()
        let keys = layout.locations.map(\.locationKey)
        #expect(keys == [nil, "business", "personal", "business@\(businessID)",
                         "business@\(ContextLayoutIDs.other)", "personal@\(personalID)"])
        #expect(layout.locations.map(\.url) == [root, root.appendingPathComponent("business", isDirectory: true),
                                                root.appendingPathComponent("personal", isDirectory: true),
                                                work, archive, drive])
        #expect(layout.locations.map(\.context) == [nil, .business, .personal, .business, .business, .personal])
        #expect(layout.locations.map(\.isRoot) == [true, false, false, false, false, false])
    }

    @Test func unreachableChosenFoldersAreNotLocations() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, nil)),
                           earlier: [chosen(ContextLayoutIDs.other, nil)])])
        #expect(layout.locations.map(\.locationKey) == [nil, "business", "personal"])
        #expect(layout.location(forKey: "business@\(businessID)") == nil)
    }

    @Test func locationForKeyFindsTheMeetingsFolderStandardAndChosen() {
        let layout = chosenLayout()
        #expect(layout.location(forKey: nil)?.url == root)
        #expect(layout.location(forKey: "business")?.url == root.appendingPathComponent("business", isDirectory: true))
        #expect(layout.location(forKey: "business@\(businessID)")?.url == work)
        #expect(layout.location(forKey: "business@\(personalID)") == nil)
        #expect(layout.location(forKey: "other") == nil)
    }

    @Test func standardFolderIsEarlierWhenCurrentIsChosen() {
        let layout = chosenLayout()
        let earlier = layout.earlierLocations(of: .business)
        #expect(earlier.map(\.locationKey) == ["business", "business@\(ContextLayoutIDs.other)"])
        #expect(MeetingsLayout.standard(root).earlierLocations(of: .business).isEmpty)
    }

    @Test func earlierLocationsListStandardAndChosen() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .personal, current: .chosen(chosen(personalID, drive)),
                           earlier: [chosen("111111111111", archive), chosen("222222222222", nil)])])
        let earlier = layout.earlierLocations(of: .personal)
        #expect(earlier.map(\.url) == [root.appendingPathComponent("personal", isDirectory: true), archive])
        #expect(layout.earlierLocations(of: .business).isEmpty)
    }

    // MARK: Targets and refusals

    @Test func chosenCurrentIsTheTargetAndIsNeverCreated() {
        #expect(chosenLayout().target(for: .context(.business))
                == .folder(work, locationKey: "business@\(businessID)", create: false))
        #expect(chosenLayout().currentLocationKey(for: .context(.personal)) == "personal@\(personalID)")
    }

    @Test func unreachableCurrentTargetIsUnavailable() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, nil)))])
        #expect(layout.target(for: .context(.business)) == .unavailable(.business))
        // Its key is still known, so a stored marker or a move can name it.
        #expect(layout.currentLocationKey(for: .context(.business)) == "business@\(businessID)")
    }

    @Test func recordingRefusalOnlyForThatContext() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, nil)))])
        #expect(layout.recordingRefusal(for: .context(.business)) == .contextFolderUnavailable(.business))
        #expect(layout.recordingRefusal(for: .context(.personal)) == nil)
        #expect(layout.recordingRefusal(for: .meetingsFolder) == nil)
    }

    // MARK: Empty earlier folders

    private func scan(counts: [String: Int]) -> LibraryScan {
        LibraryScan(entries: [], problems: [], listedCounts: counts)
    }

    @Test func emptyEarlierIDsFromAScan() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, work)),
                           earlier: [chosen("111111111111", archive), chosen("222222222222", drive),
                                     chosen("333333333333", nil), chosen("444444444444", archive)]),
            ContextFolders(context: .personal, current: .chosen(chosen(personalID, drive)))])
        let counts = ["business@\(businessID)": 0, "business@111111111111": 0, "business@222222222222": 3,
                      "business@333333333333": 0, "personal@\(personalID)": 0, "business": 0]
        // 111...: listed and empty. 222...: has meetings. 333...: unreachable. 444...: not listed.
        // The current folders and the standard folder are never dropped.
        #expect(layout.emptyEarlierIDs(in: scan(counts: counts)) == ["111111111111"])
        #expect(layout.emptyEarlierIDs(in: scan(counts: [:])).isEmpty)
    }

    // MARK: Unreachable folders and mapping

    @Test func unreachableFoldersListCurrentAndEarlier() {
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, nil, "~/A")),
                           earlier: [chosen("111111111111", archive), chosen("222222222222", nil, "~/B")]),
            ContextFolders(context: .personal, current: .chosen(chosen(personalID, drive)))])
        let list = layout.unreachableFolders()
        #expect(list.map(\.folder.id) == [businessID, "222222222222"])
        #expect(list.map(\.isCurrent) == [true, false])
        #expect(list.map(\.context) == [.business, .business])
        #expect(MeetingsLayout.standard(root).unreachableFolders().isEmpty)
    }

    @Test func mappingFoldersTransformsTheRootAndEveryChosenURL() {
        func mapped(_ url: URL) -> URL { URL(fileURLWithPath: "/real" + url.path, isDirectory: true) }
        let layout = chosenLayout().mappingFolders(mapped)
        #expect(layout.meetingsFolder == mapped(root))
        #expect(layout.standardFolder(of: .business) == mapped(root).appendingPathComponent("business", isDirectory: true))
        #expect(layout.locations.map(\.url) == chosenLayout().locations.map { mapped($0.url) })
        #expect(layout.currentLocationKey(for: .context(.business)) == "business@\(businessID)")
        let unreachable = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(chosen(businessID, nil)))])
        #expect(unreachable.mappingFolders(mapped).target(for: .context(.business)) == .unavailable(.business))
    }
}
