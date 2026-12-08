import Foundation
import Testing
import EarshotCore

struct CallRefereeTests {
    private func lcg(_ seed: UInt64, count: Int) -> [Double] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    @Test func fftMatchesNaiveDFT() {
        for seed in 1...5 {
            let frame = lcg(UInt64(seed), count: 512)
            let fast = CallReferee.power(frame)
            #expect(fast.count == 257)
            for f in stride(from: 0, through: 256, by: 7) {
                var re = 0.0, im = 0.0
                for n in 0..<512 {
                    let angle = -2.0 * Double.pi * Double(f * n % 512) / 512.0
                    re += frame[n] * cos(angle)
                    im += frame[n] * sin(angle)
                }
                let naive = re * re + im * im
                #expect(abs(fast[f] - naive) <= 1e-9 * max(naive, 1e-3), "bin \(f)")
            }
        }
    }

    @Test func windowIsSymmetricHann() {
        let w = CallReferee.window
        #expect(w.count == 512)
        #expect(w[0] == 0)
        #expect(abs(w[511]) < 1e-15)
        for k in 0..<512 { #expect(abs(w[k] - w[511 - k]) < 1e-12) }
        #expect(abs(w[1] - (0.5 - 0.5 * cos(2 * Double.pi / 511))) < 1e-15)
        #expect(w.max() ?? 0 <= 1)
    }

    @Test func bandEdgesArePinned() {
        #expect(CallReferee.bandEdges == [5, 9, 13, 19, 25, 32, 40, 49, 59, 72, 85, 101, 120, 141, 165, 192, 224])
        #expect(CallReferee.bandEdges.count == CallReferee.bandCount + 1)
        // Mel-spaced 150 to 7000 Hz: the edges follow from the bin width of 31.25 Hz.
        func mel(_ f: Double) -> Double { 2595.0 * log10(1.0 + f / 700.0) }
        func inverse(_ m: Double) -> Double { 700.0 * (pow(10, m / 2595.0) - 1.0) }
        var edges: [Int] = []
        for i in 0...16 {
            let m = mel(150) + (mel(7000) - mel(150)) * Double(i) / 16.0
            var bin = Int((inverse(m) / 31.25).rounded(.toNearestOrEven))
            if let last = edges.last, bin <= last { bin = last + 1 }
            edges.append(bin)
        }
        #expect(edges == CallReferee.bandEdges)
    }

    @Test func percentileIsNumpysLinear() {
        let values = [10.0, 1, 3, 2, 4]
        #expect(abs(CallReferee.percentile(values, 10) - 1.4) < 1e-12)
        #expect(abs(CallReferee.percentile(values, 99) - 9.76) < 1e-12)
        #expect(CallReferee.percentile(values, 0) == 1)
        #expect(CallReferee.percentile(values, 100) == 10)
        #expect(CallReferee.percentile(values, 50) == 3)
        #expect(CallReferee.percentile([7], 10) == 7)
    }

    @Test func movingAverageWindow() {
        let out = CallReferee.movingAverage((1...20).map(Double.init))
        #expect(out.count == 20)
        #expect(Array(out[0..<3]).map { ($0 * 12).rounded() } == [21, 28, 36])
        // Interior points: x[i-6] ... x[i+5].
        #expect(abs(out[10] * 12 - Double((5...16).reduce(0, +))) < 1e-9)
        // The end is zero padded.
        #expect(abs(out[19] * 12 - Double((14...20).reduce(0, +))) < 1e-9)
        #expect(CallReferee.movingAverage([]).isEmpty)
        #expect(CallReferee.movingAverage([12.0]) == [1.0])
    }

    @Test func nnlsIsNonNegativeAndSolves() {
        // G = [[2, 0], [0, 4]], c = [4, 8]: the unconstrained answer (2, 2) is feasible.
        let solved = CallReferee.nnls(gram: [2, 0, 0, 4], rhs: [4, 8], size: 2)
        #expect(abs(solved[0] - 2) < 1e-9 && abs(solved[1] - 2) < 1e-9)
        // A negative target is clamped to zero.
        let clamped = CallReferee.nnls(gram: [2, 0, 0, 4], rhs: [-4, 8], size: 2)
        #expect(clamped[0] == 0 && abs(clamped[1] - 2) < 1e-9)
        // A coupled system: G = [[2, 1], [1, 2]], c = [3, 3] gives (1, 1).
        let coupled = CallReferee.nnls(gram: [2, 1, 1, 2], rhs: [3, 3], size: 2)
        #expect(abs(coupled[0] - 1) < 1e-6 && abs(coupled[1] - 1) < 1e-6)
        // A zero diagonal does not divide by zero.
        let zero = CallReferee.nnls(gram: [0, 0, 0, 1], rhs: [0, 1], size: 2)
        #expect(zero[0] == 0 && abs(zero[1] - 1) < 1e-9)
    }

    private func powers(_ envelope: [Double]) -> BandPowers {
        BandPowers(frameCount: envelope.count, bands: (0..<CallReferee.bandCount).map { _ in envelope })
    }

    @Test func bulkLagFindsAKnownDelay() {
        let source = lcg(9, count: 600).map { max($0, 0) * 100 }
        let n = 400
        var burst = [Double](repeating: 0.001, count: n)
        for t in 0..<n where (t / 20) % 3 == 0 { burst[t] = 50 + source[t] }
        var delayed = [Double](repeating: 0.001, count: n)
        for t in 10..<n { delayed[t] = burst[t - 10] }
        #expect(CallReferee.bulkLag(callAudio: powers(burst), microphone: powers(delayed), frames: n) == 10)
        // The microphone leading gives a negative lag.
        var early = [Double](repeating: 0.001, count: n)
        for t in 0..<(n - 4) { early[t] = burst[t + 4] }
        #expect(CallReferee.bulkLag(callAudio: powers(burst), microphone: powers(early), frames: n) == -4)
    }

    @Test(arguments: [1, 7, 300, 4096])
    func bandPowerMeterIsChunkIndependent(chunk: Int) {
        let samples = lcg(3, count: 5_000).map { Float($0) }
        var whole = BandPowerMeter()
        whole.add(samples)
        var pieces = BandPowerMeter()
        var i = 0
        while i < samples.count {
            pieces.add(Array(samples[i..<min(samples.count, i + chunk)]))
            i += chunk
        }
        #expect(whole.finish() == pieces.finish())
    }

    @Test func frameCountRule() {
        for (count, frames) in [(0, 0), (511, 0), (512, 1), (767, 1), (768, 2), (51_200, 199), (51_456, 200)] {
            var meter = BandPowerMeter()
            meter.add([Float](repeating: 0.1, count: count))
            let powers = meter.finish()
            #expect(powers.frameCount == frames, "\(count) samples")
            #expect(powers.bands.count == 16)
            #expect(powers.bands.allSatisfy { $0.count == frames })
        }
    }

    @Test func bandsHoldTheEnergyOfTheirFrequencies() {
        // 1 kHz is bin 32 (31.25 Hz per bin): band 5 covers bins 32..<40.
        let tone = (0..<2048).map { Float(0.5 * sin(2 * Double.pi * 1000 * Double($0) / 16000)) }
        var meter = BandPowerMeter()
        meter.add(tone)
        let powers = meter.finish()
        let t = 2
        let loudest = (0..<16).max { powers.bands[$0][t] < powers.bands[$1][t] }
        #expect(loudest == 5)
    }

    @Test func tooShortHasNoEvidence() {
        func evidence(samples: Int) -> LocalEvidence? {
            let noise = (0..<samples).map { _ in Float(0.01) }
            var a = BandPowerMeter(), b = BandPowerMeter()
            a.add(noise)
            b.add(noise)
            return CallReferee.localEvidence(callAudio: a.finish(), microphone: b.finish())
        }
        #expect(evidence(samples: 51_200) == nil)   // 199 frames
        #expect(evidence(samples: 51_456)?.frames.count == 200)
    }

    @Test func peakMeterCountsOnlyTheFirst300Seconds() {
        var meter = ChannelPeakMeter()
        meter.add([Float](repeating: 0.001, count: ChannelPeakMeter.measuredSamples))
        meter.add([0.9])
        #expect(abs(meter.peak - 0.001) < 1e-6)
        var split = ChannelPeakMeter()
        split.add([Float](repeating: 0.002, count: ChannelPeakMeter.measuredSamples - 1))
        split.add([-0.5, 0.9])
        #expect(abs(split.peak - 0.5) < 1e-6)
        var junk = ChannelPeakMeter()
        junk.add([.nan, .infinity, -0.25])
        #expect(junk.peak == 0.25)
        #expect(ChannelPeakMeter().peak == 0)
    }
}
