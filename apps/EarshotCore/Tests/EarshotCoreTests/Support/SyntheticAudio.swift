import Foundation

/// Deterministic test signals for the capture tests. No randomness without a seed.
enum SyntheticAudio {
    static func sine(freq: Double, amp: Double, seconds: Double, rate: Int) -> [Float] {
        let count = Int((seconds * Double(rate)).rounded())
        return (0..<count).map { Float(amp * sin(2 * Double.pi * freq * Double($0) / Double(rate))) }
    }

    /// 20 ms bursts of 2 kHz at `amp` starting at each time, silence elsewhere.
    static func pings(at times: [Double], seconds: Double, rate: Int, amp: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int((seconds * Double(rate)).rounded()))
        let burst = Int(0.020 * Double(rate))
        for t in times {
            let start = Int((t * Double(rate)).rounded())
            for k in 0..<burst where start + k < out.count {
                out[start + k] = Float(amp * sin(2 * Double.pi * 2000 * Double(k) / Double(rate)))
            }
        }
        return out
    }

    /// An LCG with uniform values in -amp...amp.
    static func noise(amp: Double, count: Int, seed: UInt64) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = Double(state >> 11) / Double(1 << 53)
            return Float((unit * 2 - 1) * amp)
        }
    }

    /// Prepend zeros for `seconds` and keep the length. A negative delay drops
    /// from the start and pads the end.
    static func delayed(_ samples: [Float], by seconds: Double, rate: Int) -> [Float] {
        let n = Int((abs(seconds) * Double(rate)).rounded())
        if seconds >= 0 {
            return Array(([Float](repeating: 0, count: n) + samples).prefix(samples.count))
        }
        return Array(samples.dropFirst(n)) + [Float](repeating: 0, count: min(n, samples.count))
    }

    static func mixed(_ a: [Float], _ b: [Float]) -> [Float] {
        let n = max(a.count, b.count)
        return (0..<n).map { ($0 < a.count ? a[$0] : 0) + ($0 < b.count ? b[$0] : 0) }
    }
}
