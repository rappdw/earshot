import Foundation
import Testing
@testable import EarshotMac

@Suite struct PCM16ResamplerTests {
    /// 1 s of 1 kHz at 0.5 in `chunk`-frame pieces, then the tail.
    private func run(rate: Double, chunk: Int) throws -> (converted: [Int16], tail: [Int16]) {
        let resampler = try PCM16Resampler(inputRate: rate)
        let signal = SyntheticSignal.sine(freq: 1_000, amp: 0.5, seconds: 1, rate: rate)
        var converted: [Int16] = []
        var index = 0
        while index < signal.count {
            let end = min(index + chunk, signal.count)
            converted.append(contentsOf: resampler.convert(Array(signal[index..<end])))
            index = end
        }
        let tail = resampler.flush()
        #expect(resampler.flush().isEmpty)
        #expect(resampler.convert([0.1, 0.2]).isEmpty)
        return (converted, tail)
    }

    private func check(_ samples: [Int16]) {
        #expect(abs(samples.count - 16_000) <= 64)
        guard samples.count >= 12_000 else { return }
        let middle = samples[4_000..<12_000].map { Double($0) / 32_768 }
        let meanSquare = middle.reduce(0) { $0 + $1 * $1 } / Double(middle.count)
        let rmsDB = 10 * log10(meanSquare)
        #expect(abs(rmsDB - -9.03) < 0.5, "rms \(rmsDB) dBFS")
        var crossings = 0
        for i in 1..<middle.count where (middle[i - 1] < 0) != (middle[i] < 0) { crossings += 1 }
        // 8000 samples is half a second: 1000 crossings per second is 1000 in this window.
        #expect(abs(crossings - 1_000) <= 10, "crossings \(crossings)")
    }

    @Test func converts48kTo16k() throws {
        let result = try run(rate: 48_000, chunk: 480)
        check(result.converted + result.tail)
    }

    @Test func converts44100To16k() throws {
        let result = try run(rate: 44_100, chunk: 441)
        check(result.converted + result.tail)
    }

    @Test func flushDeliversTheTail() throws {
        let result = try run(rate: 48_000, chunk: 480)
        // The converter holds back a little; flush brings it out.
        #expect(result.converted.count <= 16_000)
        #expect(abs(result.converted.count + result.tail.count - 16_000) <= 64)
    }

    @Test func rejectsANonsenseRate() {
        #expect(throws: (any Error).self) { try PCM16Resampler(inputRate: 0) }
    }
}
