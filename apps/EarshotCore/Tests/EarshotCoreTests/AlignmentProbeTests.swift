import Foundation
import Testing
import EarshotCore

struct AlignmentProbeTests {
    private let rate = 16_000
    private let pingTimes = [1.0, 3.0, 5.0, 7.0, 9.0]

    private func pings(_ times: [Double]? = nil, amp: Double = 0.5, seconds: Double = 11) -> [Float] {
        SyntheticAudio.pings(at: times ?? pingTimes, seconds: seconds, rate: rate, amp: amp)
    }

    @Test func onsetsFindEachPingWithin1ms() {
        let found = AlignmentProbe.onsets(in: pings(), sampleRate: rate)
        #expect(found.count == 5)
        for (n, t) in zip(found, pingTimes) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.001)
        }
    }

    @Test func sustainedToneIsOneOnset() {
        let silence = [Float](repeating: 0, count: rate)
        let tone = silence + SyntheticAudio.sine(freq: 440, amp: 0.3, seconds: 3, rate: rate)
        let found = AlignmentProbe.onsets(in: tone, sampleRate: rate)
        #expect(found.count == 1)
        #expect(abs(Double(found[0]) / Double(rate) - 1.0) < 0.01)
    }

    @Test func onsetsFoundOverNoiseFloor() {
        let noise = SyntheticAudio.noise(amp: pow(10, -50.0 / 20), count: 11 * rate, seed: 7)
        let signal = SyntheticAudio.mixed(noise, pings(amp: pow(10, -10.0 / 20)))
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found.count == 5)
        for (n, t) in zip(found, pingTimes) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.002)
        }
    }

    @Test func loudNoiseRaisesTheThreshold() {
        // Noise at about -45 dB RMS is above the fixed -50 dB floor, so only the
        // "floor + 20 dB" rule lets the pings stand out.
        let noise = SyntheticAudio.noise(amp: pow(10, -40.0 / 20), count: 11 * rate, seed: 11)
        let signal = SyntheticAudio.mixed(noise, pings(amp: pow(10, -10.0 / 20)))
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found.count == 5)
        for (n, t) in zip(found, pingTimes) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.002)
        }
    }

    @Test func steadySoundJustOverThresholdIsOneOnset() {
        // 1 s of silence, then 3 s of a 500 Hz tone at -45 dB RMS: 5 dB over the
        // -50 dB threshold, so every window is loud and none is quiet. Loosening
        // the quiet rule would start a new onset every second.
        let tone = SyntheticAudio.sine(freq: 500, amp: 0.008, seconds: 3, rate: rate)
        let signal = [Float](repeating: 0, count: rate) + tone
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found.count == 1)
        #expect(abs(Double(found[0]) / Double(rate) - 1.0) < 0.01)
    }

    @Test func quietLeadIs300ms() {
        // A loud tone to 1.05 s, then a ping at 1.2 s: only 150 ms of quiet
        // before it, so the ping is not an onset. The tone that starts at 0 s
        // is not one either: no quiet lead fits before it in the file.
        let tone = SyntheticAudio.sine(freq: 500, amp: 0.3, seconds: 1.05, rate: rate)
        let ping = pings([1.2], seconds: 3)
        let signal = SyntheticAudio.mixed(tone, ping)
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found == [])
    }

    @Test func audioPlayingAtStartIsNotAPing() {
        let tone = SyntheticAudio.sine(freq: 440, amp: 0.3, seconds: 0.5, rate: rate)
        let signal = SyntheticAudio.mixed(tone, pings([1, 3, 5], seconds: 7))
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found.count == 3)
        for (n, t) in zip(found, [1.0, 3.0, 5.0]) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.001)
        }
    }

    @Test func pingAt290msIsNotAnOnset() {
        #expect(AlignmentProbe.onsets(in: pings([0.29], seconds: 3), sampleRate: rate) == [])
    }

    @Test func pingAt300msIsAnOnset() {
        let found = AlignmentProbe.onsets(in: pings([0.30], seconds: 3), sampleRate: rate)
        #expect(found.count == 1)
        if let first = found.first { #expect(abs(Double(first) / Double(rate) - 0.30) < 0.001) }
    }

    @Test func pingAt310msIsAnOnset() {
        let found = AlignmentProbe.onsets(in: pings([0.31], seconds: 3), sampleRate: rate)
        #expect(found.count == 1)
        if let first = found.first { #expect(abs(Double(first) / Double(rate) - 0.31) < 0.001) }
    }

    @Test func onsetsOffTheWindowGridAreWithin1ms() {
        let times = [1.0037, 3.0052, 5.0081, 7.0096, 9.0023]
        let found = AlignmentProbe.onsets(in: pings(times), sampleRate: rate)
        #expect(found.count == 5)
        for (n, t) in zip(found, times) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.001)
        }
    }

    @Test func ringingBeforeAPingDoesNotHideIt() {
        // 10 ms at about -53 dB just before each ping, as a resampler leaves.
        let ring = SyntheticAudio.sine(freq: 2000, amp: 0.003, seconds: 0.010, rate: rate)
        var signal = pings()
        for t in pingTimes {
            let start = Int(t * Double(rate)) - ring.count
            for (k, v) in ring.enumerated() { signal[start + k] += v }
        }
        let found = AlignmentProbe.onsets(in: signal, sampleRate: rate)
        #expect(found.count == 5)
        for (n, t) in zip(found, pingTimes) {
            #expect(abs(Double(n) / Double(rate) - t) < 0.002)
        }
    }

    @Test func refractorySuppressesDoubles() {
        let found = AlignmentProbe.onsets(in: pings([1.0, 1.5, 3.0], seconds: 5), sampleRate: rate)
        #expect(found.count == 2)
        #expect(abs(Double(found[0]) / Double(rate) - 1.0) < 0.001)
        #expect(abs(Double(found[1]) / Double(rate) - 3.0) < 0.001)
    }

    @Test func tooShortSignalHasNoOnsets() {
        #expect(AlignmentProbe.onsets(in: [Float](repeating: 0.5, count: 100), sampleRate: rate) == [])
        #expect(AlignmentProbe.onsets(in: [], sampleRate: rate) == [])
    }

    @Test func constantLagPasses() {
        let far = pings()
        let near = SyntheticAudio.delayed(far, by: 0.030, rate: rate)
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(r.passed, "\(r.problems)")
        #expect(r.pairs.count == 5)
        for p in r.pairs { #expect(abs(p.offsetMs - 30) < 1) }
        #expect(r.unpairedFar == 0)
    }

    @Test func lagOutOfRangeFails() {
        let far = pings()
        let near = SyntheticAudio.delayed(far, by: 0.200, rate: rate)
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(!r.passed)
        #expect(r.pairs.count == 5)
        #expect(r.problems.contains { $0.contains("outside -50 to 150 ms") })
    }

    @Test func negativeLagBeyondLimitFails() {
        let near = pings()
        let far = SyntheticAudio.delayed(near, by: 0.080, rate: rate)
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(!r.passed)
        #expect(r.pairs.count == 5)
        for p in r.pairs { #expect(abs(p.offsetMs - -80) < 1) }
    }

    @Test func driftFails() {
        let far = pings()
        let near = pings(pingTimes.enumerated().map { $0.element + 0.015 * Double($0.offset) })
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(!r.passed)
        #expect((r.spreadMs ?? 0) > 55)
        #expect(r.problems.contains { $0.contains("varies by") })
        #expect(!r.problems.contains { $0.contains("outside") })
    }

    @Test func tooFewPingsFails() {
        let far = pings([1, 3], seconds: 5)
        let r = AlignmentProbe.measure(near: far, far: far, sampleRate: rate)
        #expect(!r.passed)
        #expect(r.problems == ["found 2 pings on both channels, need at least 3"])
    }

    @Test func durationMismatchFails() {
        let far = pings()
        let near = far + [Float](repeating: 0, count: rate / 2)
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(!r.passed)
        #expect(r.problems.count == 1)
        #expect(r.problems[0].contains("differ in length"))
    }

    @Test func nearOutsidePairWindowIsUnpaired() {
        let far = pings()
        let near = SyntheticAudio.delayed(far, by: 0.400, rate: rate)
        let r = AlignmentProbe.measure(near: near, far: far, sampleRate: rate)
        #expect(r.pairs.isEmpty)
        #expect(r.unpairedFar == 5)
        #expect(r.spreadMs == nil)
        #expect(!r.passed)
    }

    // MARK: Exclusion

    @Test func exclusionPassesWhenFarSilentDuringTone() {
        let far = [Float](repeating: 0, count: 10 * rate)
        let r = ExclusionCheck.measure(far: far, near: nil, sampleRate: rate, toneIntervals: [2.0...8.0])
        #expect(r.passed)
        #expect(abs(r.testedSeconds - 5.6) < 1e-9)
        #expect(r.farRmsDB == -100)
        #expect(r.nearRmsDB == nil)
    }

    @Test func exclusionFailsWhenToneOnFar() {
        let far = SyntheticAudio.sine(freq: 440, amp: 0.25, seconds: 10, rate: rate)
        let r = ExclusionCheck.measure(far: far, near: nil, sampleRate: rate, toneIntervals: [2.0...8.0])
        #expect(!r.passed)
        #expect(r.problems.count == 1)
        #expect(r.problems[0].contains("heard the app's own test tone"))
        #expect(abs(r.farRmsDB - -15.05) < 0.1)
    }

    @Test func exclusionNeedsOneSecond() {
        let far = [Float](repeating: 0, count: 10 * rate)
        let r = ExclusionCheck.measure(far: far, near: nil, sampleRate: rate, toneIntervals: [2.0...3.0])
        #expect(r.problems == ["the test tone was not played for at least 1 s"])
        let none = ExclusionCheck.measure(far: far, near: nil, sampleRate: rate, toneIntervals: [])
        #expect(!none.passed)
    }

    @Test func exclusionTrimsAndClampsIntervals() {
        let far = [Float](repeating: 0, count: 5 * rate)
        // the first interval clamps to 0...5 s, the second trims to nothing
        let r = ExclusionCheck.measure(far: far, near: nil, sampleRate: rate,
                                       toneIntervals: [-1.0...7.0, 2.0...2.3])
        #expect(abs(r.testedSeconds - 5.0) < 1e-9)
        #expect(r.passed)
    }

    @Test func exclusionNearIsInformationOnly() {
        let far = [Float](repeating: 0, count: 10 * rate)
        let near = SyntheticAudio.sine(freq: 440, amp: 0.5, seconds: 10, rate: rate)
        let r = ExclusionCheck.measure(far: far, near: near, sampleRate: rate, toneIntervals: [2.0...8.0])
        #expect(r.passed)
        #expect(abs((r.nearRmsDB ?? 0) - -9.03) < 0.1)
    }
}
