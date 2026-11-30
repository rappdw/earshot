import Foundation
import Testing
import EarshotCore

struct MeetingFolderNameTests {
    @Test func slugTableMatchesCLI() throws {
        let table = try #require(try MeetingFixtures.json("slugs.json").arrayValue)
        #expect(table.count >= 10)
        var sawLong = false
        for entry in table {
            let o = try #require(entry.objectValue)
            let title = o.string("title"), cliSlug = o.string("slug")
            let expected = String(String.UnicodeScalarView(cliSlug.unicodeScalars.prefix(MeetingFolderName.maxSlugLength)))
            #expect(MeetingFolderName.slug(for: title) == expected, "title of \(title.unicodeScalars.count) scalars")
            if cliSlug.unicodeScalars.count > MeetingFolderName.maxSlugLength { sawLong = true }
        }
        #expect(sawLong)
    }

    @Test func nameFromDateAndTitle() {
        let name = MeetingFolderName(startedAt: utc(1795852800.75), title: "Weekly Sync", timeZone: zone(3600))
        #expect(name.description == "2026-11-28_090000_weekly-sync")
        #expect(name.stamp == "2026-11-28_090000")
        #expect(name.slug == "weekly-sync")
    }

    @Test func emptySlugGivesNoSuffix() {
        for title in ["!!!", "", nil, "\u{1}\u{2}"] {
            let name = MeetingFolderName(startedAt: utc(1795852800), title: title, timeZone: zone(0))
            #expect(name.description == "2026-11-28_080000")
            #expect(name.slug == nil)
        }
    }

    @Test func controlCharactersDropped() {
        #expect(MeetingFolderName.slug(for: "a\tb\nc\u{0}d e") == "abcd-e")
    }

    @Test func slugIsCapped() {
        let long = String(repeating: "ab ", count: 200)
        let slug = MeetingFolderName.slug(for: long)
        #expect(slug.unicodeScalars.count == 200)
        #expect(slug.hasPrefix("ab-ab-"))
        #expect(MeetingFolderName.slug(for: String(repeating: "x", count: 200)).count == 200)
        #expect(MeetingFolderName.slug(for: String(repeating: "x", count: 201)).count == 200)
    }

    @Test func stampUsesLocalTimeAndTruncates() {
        let d = utc(1795852800)   // 08:00:00Z
        #expect(MeetingFolderName(startedAt: d, title: nil, timeZone: zone(5 * 3600 + 1800)).stamp == "2026-11-28_133000")
        #expect(MeetingFolderName(startedAt: d, title: nil, timeZone: zone(-3 * 3600 - 1800)).stamp == "2026-11-28_043000")
        #expect(MeetingFolderName(startedAt: d, title: nil, timeZone: zone(0)).stamp == "2026-11-28_080000")
        #expect(MeetingFolderName(startedAt: utc(1795910399.999), title: nil, timeZone: zone(0)).stamp == "2026-11-28_235959")
    }

    @Test func parsesNamesWithAndWithoutSlug() throws {
        let plain = try #require(MeetingFolderName(parsing: "2026-11-28_090000"))
        #expect(plain.slug == nil)
        #expect((plain.year, plain.month, plain.day, plain.hour, plain.minute, plain.second) == (2026, 11, 28, 9, 0, 0))
        let slugged = try #require(MeetingFolderName(parsing: "2026-11-28_090000_Weekly Sync_2"))
        #expect(slugged.slug == "Weekly Sync_2")
        let unicode = try #require(MeetingFolderName(parsing: "2026-11-28_090000_日本"))
        #expect(unicode.slug == "日本")
        #expect(unicode.description == "2026-11-28_090000_日本")
    }

    @Test func rejectsMalformedNames() {
        for bad in ["2026-11-28_0900_x", "2026-13-01_090000", "2026-11-28_090000_", "2026-11-AA_090000",
                    "2026-11-28-090000", "2026-11-28_090000x", "2026-00-10_090000", "2026-11-32_090000",
                    "2026-11-28_240000", "2026-11-28_096000", "2026-11-28_090060", "", "meeting",
                    "２０２６-11-28_090000"] {
            #expect(MeetingFolderName(parsing: bad) == nil, "\(bad)")
        }
    }

    @Test func parsedDateRoundTrips() throws {
        let z = zone(3600)
        let name = MeetingFolderName(startedAt: utc(1795852800), title: "x", timeZone: z)
        let parsed = try #require(MeetingFolderName(parsing: name.description))
        #expect(parsed == name)
        #expect(parsed.date(in: z) == utc(1795852800))
        #expect(MeetingFolderName(parsing: "2026-02-31_090000")?.date(in: z) == nil)
    }

    @Test func collisionSuffix() throws {
        let named = try #require(MeetingFolderName(parsing: "2026-11-28_090000_weekly-sync"))
        #expect(named.withCollisionSuffix(2).description == "2026-11-28_090000_weekly-sync-2")
        let bare = try #require(MeetingFolderName(parsing: "2026-11-28_090000"))
        #expect(bare.withCollisionSuffix(2).description == "2026-11-28_090000_2")
        #expect(bare.withCollisionSuffix(2).slug == "2")
    }
}
