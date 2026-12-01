import Foundation
import Testing
import EarshotCore

struct MacLibrarySectionTests {
    private typealias F = LibraryFixtures

    /// A meetings folder with `business` business, `personal` personal and `root` root meetings.
    private func build(_ dir: URL, business: Int, personal: Int, root: Int) throws {
        let fm = FileManager.default
        for (context, count) in [("business", business), ("personal", personal)] {
            let parent = dir.appendingPathComponent(context, isDirectory: true)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            for index in 0..<count {
                try MacLibraryFixtures.cliCallMeeting(in: parent, name: "2026-11-2\(index)_140000_\(context)")
            }
        }
        for index in 0..<root {
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: "2026-11-1\(index)_140000_root")
        }
    }

    @Test func itemsListAllBusinessPersonalInOrder() throws {
        try F.withDirectory { dir in
            try build(dir, business: 1, personal: 1, root: 1)
            let items = MacLibrarySidebarItem.items(for: try library(dir).scan())
            #expect(items.map(\.section) == [.all, .business, .personal, .other])
            #expect(items.map(\.id) == [.all, .business, .personal, .other])
            #expect(MacLibrarySection.allCases.map(\.title) == ["All meetings", "Business", "Personal", "Other"])
        }
    }

    @Test func otherAppearsOnlyWithRootMeetings() throws {
        try F.withDirectory { dir in
            try build(dir, business: 1, personal: 0, root: 0)
            let without = MacLibrarySidebarItem.items(for: try library(dir).scan())
            #expect(without.map(\.section) == [.all, .business, .personal])
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: "2026-11-05_140000_root")
            let with = MacLibrarySidebarItem.items(for: try library(dir).scan())
            #expect(with.map(\.section) == [.all, .business, .personal, .other])
        }
    }

    @Test func countsEachSection() throws {
        try F.withDirectory { dir in
            try build(dir, business: 2, personal: 1, root: 3)
            let items = MacLibrarySidebarItem.items(for: try library(dir).scan())
            #expect(items.map(\.count) == [6, 2, 1, 3])
        }
    }

    @Test func emptyFolderStillListsThreeSections() throws {
        try F.withDirectory { dir in
            let items = MacLibrarySidebarItem.items(for: try library(dir).scan())
            #expect(items == [MacLibrarySidebarItem(section: .all, count: 0),
                              MacLibrarySidebarItem(section: .business, count: 0),
                              MacLibrarySidebarItem(section: .personal, count: 0)])
        }
    }

    @Test func sectionFiltersEntries() throws {
        try F.withDirectory { dir in
            try build(dir, business: 1, personal: 1, root: 1)
            let entries = try library(dir).scan().entries
            func contexts(_ section: MacLibrarySection) -> [MeetingContext?] {
                entries.filter { section.contains($0) }.map(\.context)
            }
            #expect(contexts(.all).count == 3)
            #expect(contexts(.business) == [.business])
            #expect(contexts(.personal) == [.personal])
            #expect(contexts(.other) == [nil])
        }
    }
}
