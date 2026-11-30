import Foundation
import Testing
import EarshotCore

struct AudioLevelTests {
    @Test func silenceIsFloor() {
        #expect(AudioLevel.measure([]) == .silent)
        #expect(AudioLevel.measure([0, 0, 0]) == .silent)
        #expect(AudioLevel.dB(amplitude: 0) == -100)
        #expect(AudioLevel.dB(amplitude: .nan) == -100)
        #expect(AudioLevel.dB(amplitude: 1e-9) == -100)
    }

    @Test func fullScaleSineIsMinus3dB() {
        let level = AudioLevel.measure(SyntheticAudio.sine(freq: 1000, amp: 1, seconds: 1, rate: 16000))
        #expect(abs(level.rmsDB - -3.01) < 0.05)
        #expect(abs(level.peakDB) < 0.01)
    }

    @Test func halfScaleSineIsMinus9dB() {
        let level = AudioLevel.measure(SyntheticAudio.sine(freq: 1000, amp: 0.5, seconds: 1, rate: 16000))
        #expect(abs(level.rmsDB - -9.03) < 0.05)
        #expect(abs(level.peakDB - -6.02) < 0.05)
    }

    @Test func nonFiniteSamplesCountAsZero() {
        let level = AudioLevel.measure([.nan, .infinity, -.infinity, 0.5])
        // mean square is 0.25 / 4
        #expect(abs(level.rmsDB - AudioLevel.dB(amplitude: (0.25 / 4).squareRoot())) < 1e-9)
        #expect(abs(level.peakDB - -6.02) < 0.05)
    }

    @Test func meterFractionClampsAndScales() {
        #expect(AudioLevel.meterFraction(-100) == 0)
        #expect(AudioLevel.meterFraction(-60) == 0)
        #expect(AudioLevel.meterFraction(-30) == 0.5)
        #expect(AudioLevel.meterFraction(0) == 1)
        #expect(AudioLevel.meterFraction(3) == 1)
        #expect(AudioLevel.meterFraction(-20, rangeDB: -40) == 0.5)
    }

    @Test func accumulatorAveragesSinceLastTakeAndResets() {
        var acc = LevelAccumulator()
        acc.add([0.5, 0.5])
        acc.add([0.5, 0.5])
        let first = acc.take()
        #expect(abs(first.rmsDB - -6.02) < 0.05)
        acc.add([0.1])
        let second = acc.take()
        #expect(abs(second.rmsDB - -20) < 0.05)
    }

    @Test func accumulatorKeepsMaxPeak() {
        var acc = LevelAccumulator()
        acc.add([0.1, -0.8])
        acc.add([0.2])
        #expect(abs(acc.take().peakDB - AudioLevel.dB(amplitude: 0.8)) < 1e-5)
    }

    @Test func takeWithNothingAddedIsSilent() {
        var acc = LevelAccumulator()
        #expect(acc.take() == .silent)
        acc.add([0.5])
        _ = acc.take()
        #expect(acc.take() == .silent)
    }

    @Test func silenceRunFindsLongestExactZeroRun() {
        var t = SilenceRunTracker(sampleRate: 10)
        t.add([1, 0, 0, 0, 1, 0, 0, 1])
        #expect(t.longestRunSeconds == 0.3)
    }

    @Test func tinyNonZeroBreaksARun() {
        var t = SilenceRunTracker(sampleRate: 10)
        t.add([0, 0, 0, 0.000001, 0, 0, 0])
        #expect(t.longestRunSeconds == 0.3)
    }

    @Test func runsLongerThanThresholdAreCounted() {
        var t = SilenceRunTracker(sampleRate: 10, reportRunsLongerThan: 2)
        // threshold is 20 samples: 20 zeros is not longer, 21 is
        t.add([Float](repeating: 0, count: 20) + [1])
        #expect(t.longRunCount == 0)
        t.add([Float](repeating: 0, count: 21) + [1])
        #expect(t.longRunCount == 1)
        t.add([Float](repeating: 0, count: 25))
        #expect(t.longRunCount == 2)
    }

    @Test func runSpanningCallsIsJoined() {
        var t = SilenceRunTracker(sampleRate: 10, reportRunsLongerThan: 2)
        t.add([Float](repeating: 0, count: 15))
        #expect(t.longRunCount == 0)
        t.add([Float](repeating: 0, count: 15))
        #expect(t.longRunCount == 1)
        #expect(t.longestRunSeconds == 3.0)
    }
}
