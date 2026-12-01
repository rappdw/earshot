import Foundation
import Testing
import EarshotCore

struct RetentionScheduleTests {
    private let last = FakeClock.defaultStart

    @Test func firstSweepIsDue() {
        #expect(RetentionSchedule.isDue(lastSweep: nil, now: last))
    }

    @Test func dueAfterOneDay() {
        #expect(RetentionSchedule.interval == 86_400)
        #expect(RetentionSchedule.isDue(lastSweep: last, now: last.addingTimeInterval(86_400)))
    }

    @Test func notDueWithinADay() {
        #expect(!RetentionSchedule.isDue(lastSweep: last, now: last.addingTimeInterval(86_399)))
        #expect(!RetentionSchedule.isDue(lastSweep: last, now: last))
    }

    @Test func dueWhenClockMovedBack() {
        #expect(RetentionSchedule.isDue(lastSweep: last, now: last.addingTimeInterval(-1)))
    }
}
