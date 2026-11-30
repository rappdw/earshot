import Foundation
import Testing
import EarshotCore

struct MeetingTimeTests {
    // 2026-11-28T08:00:00Z
    private let base = utc(1795852800)

    @Test func folderStamp() {
        #expect(MeetingTime.folderStamp(base, timeZone: zone(3600)) == "2026-11-28_090000")
        #expect(MeetingTime.folderStamp(base, timeZone: zone(0)) == "2026-11-28_080000")
        #expect(MeetingTime.folderStamp(utc(1795852800 + 5 * 3600 + 30 * 60 + 61), timeZone: zone(-3 * 3600 - 1800)) == "2026-11-28_100101")
    }

    @Test func cliTimestampHasNoColon() {
        #expect(MeetingTime.cliTimestamp(base, timeZone: zone(3600)) == "2026-11-28T09:00:00+0100")
        #expect(MeetingTime.cliTimestamp(base, timeZone: zone(-3 * 3600 - 1800)) == "2026-11-28T04:30:00-0330")
        #expect(MeetingTime.cliTimestamp(base, timeZone: zone(0)) == "2026-11-28T08:00:00+0000")
    }

    @Test func isoSecondsHasColon() {
        #expect(MeetingTime.isoSeconds(base, timeZone: zone(3600)) == "2026-11-28T09:00:00+01:00")
        #expect(MeetingTime.isoSeconds(base, timeZone: zone(-3 * 3600 - 1800)) == "2026-11-28T04:30:00-03:30")
        #expect(MeetingTime.isoSeconds(base, timeZone: zone(0)) == "2026-11-28T08:00:00+00:00")
    }

    @Test func offsetSecondsOnlyInIso() {
        let z = zone(3600 + 15)
        #expect(MeetingTime.isoSeconds(base, timeZone: z) == "2026-11-28T09:00:15+01:00:15")
        #expect(MeetingTime.cliTimestamp(base, timeZone: z) == "2026-11-28T09:00:15+0100")
    }

    @Test func fractionsTruncate() {
        let d = utc(1795852800.999)
        #expect(MeetingTime.folderStamp(d, timeZone: zone(0)) == "2026-11-28_080000")
        #expect(MeetingTime.folderStamp(utc(1795910399.999), timeZone: zone(0)) == "2026-11-28_235959")
        #expect(MeetingTime.isoSeconds(d, timeZone: zone(0)) == "2026-11-28T08:00:00+00:00")
    }

    @Test func parseAcceptsAllForms() throws {
        #expect(MeetingTime.parse("2026-11-28T09:00:00+0100") == base)
        #expect(MeetingTime.parse("2026-11-28T09:00:00+01:00") == base)
        #expect(MeetingTime.parse("2026-11-28T08:00:00Z") == base)
        #expect(MeetingTime.parse("2026-11-28T04:30:00-03:30") == base)
        let fractional = try #require(MeetingTime.parse("2026-11-28T08:00:00.5Z"))
        #expect(fractional.timeIntervalSince1970 == 1795852800.5)
        for bad in ["", "2026-11-28", "2026-11-28 09:00:00+0100", "2026-13-28T09:00:00Z", "2026-02-30T09:00:00Z",
                    "2026-11-28T09:00:00", "2026-11-28T25:00:00Z", "not a date", "2026-11-28T09:00:00+01"] {
            #expect(MeetingTime.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func parseRoundTripsWhatItWrites() {
        let z = zone(5 * 3600 + 1800)
        #expect(MeetingTime.parse(MeetingTime.cliTimestamp(base, timeZone: z)) == base)
        #expect(MeetingTime.parse(MeetingTime.isoSeconds(base, timeZone: z)) == base)
    }
}
