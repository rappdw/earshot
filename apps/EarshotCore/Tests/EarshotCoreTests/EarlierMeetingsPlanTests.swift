import Foundation
import Testing
import EarshotCore

struct EarlierMeetingsPlanTests {
    private let businessID = ContextLayoutIDs.business
    private let otherID = ContextLayoutIDs.other
    private let home = URL(fileURLWithPath: "/nonexistent-home", isDirectory: true)
    private let utc = MacTranscriberHarness.utc

    private func standard(_ h: MacTranscriberHarness, _ context: String) -> URL {
        h.root.appendingPathComponent(context, isDirectory: true)
    }

    // MARK: Counts

    @Test func countsMeetingsInReachableEarlierFoldersPerContext() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let archive = try h.chosenFolder("Archive")
        let layout = h.layout(business: h.chosen(businessID, work), businessEarlier: [h.chosen(otherID, archive)])
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        try h.namedCall("2026-11-02_090000_b", in: standard(h, "business"))
        try h.namedCall("2026-11-03_090000_c", in: archive)
        try h.namedCall("2026-11-04_090000_current", in: work)
        try h.namedCall("2026-11-05_090000_p", in: standard(h, "personal"))
        // Not meetings: a hidden folder and a folder with no marker file.
        try FileManager.default.createDirectory(at: archive.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archive.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try h.namedCall("2026-11-06_090000_top", in: h.root)

        let counts = try EarlierMeetings.counts(layout: layout, timeZone: utc)
        #expect(counts == [.business: 3, .personal: 0])
    }

    @Test func countsAreZeroOnTheStandardLayout() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        try h.namedCall("2026-11-02_090000_b", in: standard(h, "personal"))
        let counts = try EarlierMeetings.counts(layout: h.layout(), timeZone: utc)
        #expect(counts == [.business: 0, .personal: 0])
    }

    @Test func unreachableEarlierFolderIsNotCounted() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work), businessEarlier: [h.chosen(otherID, nil)])
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        let counts = try EarlierMeetings.counts(layout: layout, timeZone: utc)
        #expect(counts[.business] == 1)
        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home)
        #expect(plan.folders.count == 1)
        #expect(plan.total == 1)
    }

    @Test func countStopsWhenCancelled() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let layout = h.layout(business: h.chosen(businessID, try h.chosenFolder("Work")))
        #expect(throws: CancellationError.self) {
            _ = try EarlierMeetings.counts(layout: layout, timeZone: utc, isCancelled: { true })
        }
        #expect(throws: CancellationError.self) {
            _ = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home,
                                             isCancelled: { true })
        }
    }

    // MARK: Plan

    @Test func planTakesEveryReachableEarlierFolder() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let archive = try h.chosenFolder("Archive")
        let gone = try h.chosenFolder("Gone")
        let layout = h.layout(business: h.chosen(businessID, work),
                              businessEarlier: [h.chosen(otherID, archive), h.chosen("00aa00aa00aa", gone)])
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        try h.namedCall("2026-11-03_090000_c", in: archive)
        try h.namedCall("2026-11-04_090000_current", in: work)
        try h.namedCall("2026-11-05_090000_p", in: standard(h, "personal"))

        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home)
        #expect(plan.context == .business)
        #expect(plan.destinationName == "Work")
        #expect(plan.total == 2)
        #expect(plan.keys == ["business/2026-11-01_090000_a", "business@\(otherID)/2026-11-03_090000_c"])
        #expect(plan.folders.map(\.location.url.lastPathComponent) == ["business", "Archive"])
        #expect(plan.folders.map(\.displayPath) == [standard(h, "business").path, archive.path])
        // Personal has no earlier folder.
        let personal = try EarlierMeetingsPlan.make(layout: layout, context: .personal, timeZone: utc, home: home)
        #expect(personal.total == 0)
        #expect(personal.folders.isEmpty)
        #expect(personal.destinationName == "personal")
    }

    @Test func planOrdersFoldersByLayoutAndMeetingsByName() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let first = try h.chosenFolder("First")
        let second = try h.chosenFolder("Second")
        let layout = h.layout(business: h.chosen(businessID, work),
                              businessEarlier: [h.chosen(otherID, second), h.chosen("00aa00aa00aa", first)])
        try h.namedCall("2026-11-09_090000_z", in: standard(h, "business"))
        try h.namedCall("2026-11-02_090000_b", in: standard(h, "business"))
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        try h.namedCall("2026-11-05_090000_s", in: second)
        try h.namedCall("2026-11-04_090000_f", in: first)

        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home)
        #expect(plan.keys == [
            "business/2026-11-01_090000_a", "business/2026-11-02_090000_b", "business/2026-11-09_090000_z",
            "business@\(otherID)/2026-11-05_090000_s", "business@00aa00aa00aa/2026-11-04_090000_f",
        ])
    }

    @Test func planTitleIsTheRecordTitleElseTheFolderName() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let layout = h.layout(business: h.chosen(businessID, try h.chosenFolder("Work")))
        try h.namedCall("2026-11-01_090000_titled", in: standard(h, "business"), title: "  Budget \u{201C}review\u{201D} \u{1F4C8} ")
        try h.namedCall("2026-11-02_090000_blank", in: standard(h, "business"), title: "   ")
        try h.namedCall("2026-11-03_090000_none", in: standard(h, "business"), title: nil)
        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home)
        #expect(plan.titles["business/2026-11-01_090000_titled"] == "Budget \u{201C}review\u{201D} \u{1F4C8}")
        #expect(plan.titles["business/2026-11-02_090000_blank"] == "2026-11-02_090000_blank")
        #expect(plan.titles["business/2026-11-03_090000_none"] == "2026-11-03_090000_none")
    }

    @Test func destinationNameIsTheLastComponentOfTheCurrentFolder() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Deep/Work Folder")
        let layout = h.layout(business: h.chosen(businessID, work))
        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: home)
        #expect(plan.destinationName == "Work Folder")
        // A current folder that cannot be reached: the display path's last component.
        let lost = h.layout(business: h.chosen(businessID, nil, path: "~/Drive/Meetings"))
        let lostPlan = try EarlierMeetingsPlan.make(layout: lost, context: .business, timeZone: utc, home: home)
        #expect(lostPlan.destinationName == "Meetings")
        #expect(EarlierMeetings.destinationName(layout: lost, context: .business) == "Meetings")
        #expect(EarlierMeetings.destinationName(layout: layout, context: .business) == "Work Folder")
        #expect(EarlierMeetings.destinationName(layout: layout, context: .personal) == "personal")
    }

    @Test func planUsesTheHomeForDisplayPaths() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let layout = h.layout(business: h.chosen(businessID, try h.chosenFolder("Work")))
        try h.namedCall("2026-11-01_090000_a", in: standard(h, "business"))
        let plan = try EarlierMeetingsPlan.make(layout: layout, context: .business, timeZone: utc, home: h.dir)
        #expect(plan.folders.map(\.displayPath) == ["~/Meetings/business"])
    }
}
