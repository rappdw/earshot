import Foundation

/// Test-only signals. The Mac tests may not import the shared package, so this
/// is a small copy of what the package tests use.
enum SyntheticSignal {
    static func sine(freq: Double, amp: Double, seconds: Double, rate: Double) -> [Float] {
        let count = Int((seconds * rate).rounded())
        return (0..<count).map { Float(amp * sin(2 * Double.pi * freq * Double($0) / rate)) }
    }

    /// 20 ms bursts of 2 kHz at `amp` starting at each time, silence elsewhere.
    static func pings(at times: [Double], seconds: Double, rate: Double, amp: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int((seconds * rate).rounded()))
        let burst = Int(0.020 * rate)
        for t in times {
            let start = Int((t * rate).rounded())
            for k in 0..<burst where start + k < out.count {
                out[start + k] = Float(amp * sin(2 * Double.pi * 2000 * Double(k) / rate))
            }
        }
        return out
    }

    /// Prepend zeros for `seconds` and keep the length.
    static func delayed(_ samples: [Float], by seconds: Double, rate: Double) -> [Float] {
        let n = Int((seconds * rate).rounded())
        return Array(([Float](repeating: 0, count: n) + samples).prefix(samples.count))
    }
}
