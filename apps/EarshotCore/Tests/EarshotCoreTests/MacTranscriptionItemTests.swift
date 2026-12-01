import Foundation
import Testing
import EarshotCore

struct MacTranscriptionItemTests {
    private func scan(_ h: MacTranscriberHarness) throws -> [LibraryEntry] {
        try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: MacTranscriberHarness.utc).scan().entries
    }

    private func item(_ id: String, _ started: Double?) -> MacTranscriptionItem {
        MacTranscriptionItem(id: id, title: id, startedAt: started.map { Date(timeIntervalSince1970: $0) },
                             status: .waiting, notices: [])
    }

    @Test func keyNamesContextAndFolder() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let business = try h.callMeeting(context: "business")
        let personal = try h.callMeeting(context: "personal")
        let loose = try h.callMeeting(context: nil)
        let entries = try scan(h)
        #expect(entries.count == 3)
        let keys = Set(entries.map { MacTranscriptionItem.key(for: $0) })
        #expect(keys == ["business/" + business.name, "personal/" + personal.name, loose.name])
    }

    @Test func titleFallsBackToFolderName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let titled = try h.callMeeting(title: "Weekly sync")
        let untitled = try h.callMeeting(title: nil)
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.lastItem(titled)?.title == "Weekly sync")
        #expect(h.lastItem(untitled)?.title == untitled.name)
    }

    @Test func menuShowsNewestThree() {
        let items = [item("a", 1), item("b", 5), item("c", 3), item("d", 4), item("e", nil)]
        #expect(MacTranscriptionItem.menuItems(items).map(\.id) == ["b", "d", "c"])
        #expect(MacTranscriptionItem.menuItems(items, limit: 4).map(\.id) == ["b", "d", "c", "a"])
        #expect(MacTranscriptionItem.menuItems(Array(items.prefix(2))).map(\.id) == ["b", "a"])
        #expect(MacTranscriptionItem.menuItems(items, limit: 0).isEmpty)
    }

    @Test func newestFirstOrder() {
        let sorted = [item("a", 1), item("b", 5), item("c", nil), item("d", 5), item("e", nil)]
            .sorted(by: MacTranscriptionItem.newestFirst)
        // startedAt descending, nil last, ties by id descending.
        #expect(sorted.map(\.id) == ["d", "b", "a", "e", "c"])
    }
}
