import Foundation
import Testing
import EarshotCore

struct ClockTests {
    @Test func systemClockNowIsCurrent() {
        let before = Date()
        let now = SystemClock().now()
        let after = Date()
        #expect(before <= now && now <= after)
    }

    @Test func systemClockDoesNotWaitForZeroNegativeOrNonFinite() async throws {
        let c = SystemClock()
        for s in [0, -1, TimeInterval.nan, .infinity, -.infinity] {
            try await c.sleep(seconds: s)
        }
    }

    @Test func systemClockSleepThrowsWhenCancelled() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await SystemClock().sleep(seconds: 0)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func fakeStartsAtDefaultStart() {
        #expect(FakeClock().now() == FakeClock.defaultStart)
        let f = ISO8601DateFormatter()
        #expect(f.string(from: FakeClock.defaultStart) == "2026-11-28T09:00:00Z")
        let d = Date(timeIntervalSince1970: 5)
        #expect(FakeClock(start: d).now() == d)
    }

    @Test func fakeSleepAdvancesNowAndRecords() async throws {
        let c = FakeClock()
        try await c.sleep(seconds: 2.5)
        try await c.sleep(seconds: 10)
        #expect(c.now() == FakeClock.defaultStart.addingTimeInterval(12.5))
        #expect(c.sleeps == [2.5, 10])
    }

    @Test func fakeRecordsNonPositiveSleepsWithoutAdvancing() async throws {
        let c = FakeClock()
        for s in [0, -3, TimeInterval.nan, .infinity] { try await c.sleep(seconds: s) }
        #expect(c.now() == FakeClock.defaultStart)
        #expect(c.sleeps.count == 4)
        #expect(c.sleeps[1] == -3)
        #expect(c.sleeps[2].isNaN)
        #expect(c.sleeps[3] == .infinity)
    }

    @Test func fakeAdvanceAndSet() {
        let c = FakeClock()
        c.advance(by: 60)
        #expect(c.now() == FakeClock.defaultStart.addingTimeInterval(60))
        let d = Date(timeIntervalSince1970: 100)
        c.set(now: d)
        #expect(c.now() == d)
        #expect(c.sleeps.isEmpty)
    }

    @Test func fakeThrowsScriptedSleepFailureOnce() async throws {
        struct Boom: Error {}
        let c = FakeClock()
        c.failNextSleep(with: Boom())
        await #expect(throws: Boom.self) { try await c.sleep(seconds: 5) }
        #expect(c.now() == FakeClock.defaultStart)
        try await c.sleep(seconds: 5)
        #expect(c.now() == FakeClock.defaultStart.addingTimeInterval(5))
        #expect(c.sleeps == [5, 5])
    }

    @Test func fakeSleepThrowsWhenCancelled() async {
        let c = FakeClock()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await c.sleep(seconds: 5)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(c.now() == FakeClock.defaultStart)
        #expect(c.sleeps == [5])
    }
}
