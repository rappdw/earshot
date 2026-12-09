import Foundation
import Testing
import EarshotCore

struct NearSwitchGapTests {
    private let ms: UInt64 = 1_000_000
    private let base: UInt64 = 5_000_000_000

    @Test func positiveGap() {
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base + 10 * ms) == 160)
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base) == 0)
    }

    @Test func overlap() {
        #expect(NearSwitchGap.frames(previousEndNanos: base + 10 * ms, nextStartNanos: base) == -160)
    }

    @Test func clamps() {
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base + 60_000 * ms) == 80_000)
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base + 5_000 * ms) == 80_000)
        #expect(NearSwitchGap.frames(previousEndNanos: base + 60_000 * ms, nextStartNanos: base) == -1_600)
        #expect(NearSwitchGap.frames(previousEndNanos: base + 100 * ms, nextStartNanos: base) == -1_600)
        #expect(NearSwitchGap.maxGapFrames == 80_000)
        #expect(NearSwitchGap.maxOverlapFrames == 1_600)
    }

    @Test func noUnsignedUnderflow() {
        // The new buffer starts before the old one ended: a plain UInt64
        // subtraction would trap.
        #expect(NearSwitchGap.frames(previousEndNanos: UInt64.max, nextStartNanos: 0) == -1_600)
        #expect(NearSwitchGap.frames(previousEndNanos: 1, nextStartNanos: 0) == 0)
        #expect(NearSwitchGap.frames(previousEndNanos: 0, nextStartNanos: UInt64.max) == 80_000)
    }

    @Test func halfAFrameRoundsAwayFromZero() {
        // 1 frame is 62 500 ns; half of it is 31 250 ns.
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base + 31_250) == 1)
        #expect(NearSwitchGap.frames(previousEndNanos: base + 31_250, nextStartNanos: base) == -1)
        #expect(NearSwitchGap.frames(previousEndNanos: base, nextStartNanos: base + 31_249) == 0)
    }

    @Test func endNanos() {
        // 480 frames at 48 kHz is 10 ms.
        #expect(NearSwitchGap.endNanos(firstSampleNanos: base, frames: 480, sampleRate: 48_000) == base + 10 * ms)
        #expect(NearSwitchGap.endNanos(firstSampleNanos: base, frames: 0, sampleRate: 48_000) == base)
        #expect(NearSwitchGap.endNanos(firstSampleNanos: base, frames: 100, sampleRate: 0) == base)
        #expect(NearSwitchGap.endNanos(firstSampleNanos: UInt64.max - 1, frames: 480, sampleRate: 48_000) == UInt64.max)
        #expect(NearSwitchGap.endNanos(firstSampleNanos: 0, frames: Int.max, sampleRate: 1) > 0)
    }

    @Test func endThenGapRoundTrip() {
        let end = NearSwitchGap.endNanos(firstSampleNanos: base, frames: 4_800, sampleRate: 48_000)
        #expect(NearSwitchGap.frames(previousEndNanos: end, nextStartNanos: base + 105 * ms) == 80)
    }
}
