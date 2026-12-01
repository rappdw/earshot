import Foundation

/// What counts as aligned. The near channel hears a ping through the speakers
/// and the mic, so it lags the system-audio tap by the output latency, the air
/// and the input latency. A constant lag is harmless; bleed removal matches
/// segments that last seconds by 50% overlap. What matters is that the lag stays
/// within a window and does not drift.
public struct AlignmentTolerance: Sendable, Equatable {
    public var minOffsetMs: Double = -50
    public var maxOffsetMs: Double = 150
    public var maxSpreadMs: Double = 40
    public var maxDurationDifferenceSeconds: Double = 0.1
    public var minPairs: Int = 3
    public static let standard = AlignmentTolerance()

    public init() {}
}

public struct OnsetPair: Sendable, Equatable {
    public let farSeconds: Double
    public let nearSeconds: Double

    public init(farSeconds: Double, nearSeconds: Double) {
        self.farSeconds = farSeconds
        self.nearSeconds = nearSeconds
    }

    /// (near - far) * 1000
    public var offsetMs: Double { (nearSeconds - farSeconds) * 1000 }
}

public struct AlignmentReport: Sendable, Equatable {
    public let farOnsets: [Double]
    public let nearOnsets: [Double]
    public let pairs: [OnsetPair]
    public let unpairedFar: Int
    public let nearDurationSeconds: Double
    public let farDurationSeconds: Double
    public let spreadMs: Double?
    public let problems: [String]

    public init(farOnsets: [Double], nearOnsets: [Double], pairs: [OnsetPair], unpairedFar: Int,
                nearDurationSeconds: Double, farDurationSeconds: Double, spreadMs: Double?,
                problems: [String]) {
        self.farOnsets = farOnsets
        self.nearOnsets = nearOnsets
        self.pairs = pairs
        self.unpairedFar = unpairedFar
        self.nearDurationSeconds = nearDurationSeconds
        self.farDurationSeconds = farDurationSeconds
        self.spreadMs = spreadMs
        self.problems = problems
    }

    public var passed: Bool { problems.isEmpty }
}

public enum AlignmentProbe {
    public static let windowSeconds = 0.010
    public static let quietLeadSeconds = 0.300
    public static let refractorySeconds = 1.0
    /// near - far, seconds.
    public static let pairWindow: ClosedRange<Double> = -0.1...0.3

    /// Onset sample indexes, ascending. An onset is a 10 ms window that is loud
    /// against the file's own noise floor, after 300 ms of the file in which no window
    /// reached the threshold, and at least 1 s after the previous onset.
    /// "Quiet" means below the threshold itself, not 10 dB under it: a resampler
    /// rings a little before a burst, and a 10 dB margin made that ringing hide
    /// the burst (found in CI, step 18).
    public static func onsets(in samples: [Float], sampleRate: Int) -> [Int] {
        let w = Int((Double(sampleRate) * windowSeconds).rounded())
        guard w > 0 else { return [] }
        let windowCount = samples.count / w
        guard windowCount >= 2 else { return [] }

        var dBs = [Double](repeating: AudioLevel.floorDB, count: windowCount)
        for i in 0..<windowCount {
            var sum = 0.0
            for n in (i * w)..<((i + 1) * w) {
                let v = samples[n].isFinite ? Double(samples[n]) : 0
                sum += v * v
            }
            let meanSquare = sum / Double(w)
            dBs[i] = meanSquare > 0 ? max(AudioLevel.floorDB, 10 * log10(meanSquare)) : AudioLevel.floorDB
        }

        let floor = dBs.sorted()[windowCount / 10]
        let threshold = max(floor + 20, -50)
        let quietBelow = threshold
        let quietWindows = Int((quietLeadSeconds / windowSeconds).rounded())
        let refractoryWindows = Int((refractorySeconds / windowSeconds).rounded())
        let amplitudeThreshold = pow(10, threshold / 20)

        var result: [Int] = []
        var lastOnsetWindow: Int?
        for i in 0..<windowCount where dBs[i] >= threshold {
            // A full quiet lead must fit before the window inside the file.
            if i < quietWindows { continue }
            if let last = lastOnsetWindow, i - last < refractoryWindows { continue }
            let from = max(0, i - quietWindows)
            var quiet = true
            for j in from..<i where dBs[j] >= quietBelow {
                quiet = false
                break
            }
            guard quiet else { continue }
            let lo = max(0, (i - 1) * w)
            let hi = min(samples.count, (i + 1) * w)
            var onset = i * w
            for n in lo..<hi where samples[n].isFinite && Double(abs(samples[n])) >= amplitudeThreshold {
                onset = n
                break
            }
            result.append(onset)
            lastOnsetWindow = i
        }
        return result
    }

    public static func measure(near: [Float], far: [Float], sampleRate: Int,
                               tolerance: AlignmentTolerance = .standard) -> AlignmentReport {
        let rate = Double(max(1, sampleRate))
        let farOnsets = onsets(in: far, sampleRate: sampleRate).map { Double($0) / rate }
        let nearOnsets = onsets(in: near, sampleRate: sampleRate).map { Double($0) / rate }

        var used = [Bool](repeating: false, count: nearOnsets.count)
        var pairs: [OnsetPair] = []
        var unpaired = 0
        for f in farOnsets {
            var matched = false
            for (k, n) in nearOnsets.enumerated() where !used[k] && pairWindow.contains(n - f) {
                used[k] = true
                pairs.append(OnsetPair(farSeconds: f, nearSeconds: n))
                matched = true
                break
            }
            if !matched { unpaired += 1 }
        }

        let offsets = pairs.map(\.offsetMs)
        var spread: Double?
        if let lo = offsets.min(), let hi = offsets.max() { spread = hi - lo }
        let nearDuration = Double(near.count) / rate
        let farDuration = Double(far.count) / rate

        var problems: [String] = []
        if pairs.count < tolerance.minPairs {
            problems.append("found \(pairs.count) pings on both channels, need at least \(tolerance.minPairs)")
        }
        for p in pairs where p.offsetMs < tolerance.minOffsetMs || p.offsetMs > tolerance.maxOffsetMs {
            problems.append(String(format: "the ping at %.1f s is %.1f ms apart on the two channels, outside %.0f to %.0f ms",
                                   p.farSeconds, p.offsetMs, tolerance.minOffsetMs, tolerance.maxOffsetMs))
        }
        if let spread, spread > tolerance.maxSpreadMs {
            problems.append(String(format: "the offset between the channels varies by %.1f ms, more than %.0f ms",
                                   spread, tolerance.maxSpreadMs))
        }
        let difference = abs(nearDuration - farDuration)
        if difference > tolerance.maxDurationDifferenceSeconds {
            problems.append(String(format: "the two files differ in length by %.2f s, more than %.2f s",
                                   difference, tolerance.maxDurationDifferenceSeconds))
        }

        return AlignmentReport(farOnsets: farOnsets, nearOnsets: nearOnsets, pairs: pairs,
                               unpairedFar: unpaired, nearDurationSeconds: nearDuration,
                               farDurationSeconds: farDuration, spreadMs: spread, problems: problems)
    }
}

public struct ExclusionReport: Sendable, Equatable {
    public let testedSeconds: Double
    public let farRmsDB: Double
    public let nearRmsDB: Double?
    public let problems: [String]

    public init(testedSeconds: Double, farRmsDB: Double, nearRmsDB: Double?, problems: [String]) {
        self.testedSeconds = testedSeconds
        self.farRmsDB = farRmsDB
        self.nearRmsDB = nearRmsDB
        self.problems = problems
    }

    public var passed: Bool { problems.isEmpty }
}

/// Checks that the app's own test tone did not reach the far channel.
public enum ExclusionCheck {
    public static let maxFarRmsDB: Double = -50
    public static let trimSeconds = 0.2
    public static let minTestedSeconds = 1.0

    public static func measure(far: [Float], near: [Float]?, sampleRate: Int,
                               toneIntervals: [ClosedRange<Double>]) -> ExclusionReport {
        let rate = Double(max(1, sampleRate))
        let farDuration = Double(far.count) / rate
        var trimmed: [ClosedRange<Double>] = []
        for interval in toneIntervals {
            let start = max(0, interval.lowerBound + trimSeconds)
            let end = min(farDuration, interval.upperBound - trimSeconds)
            if end > start { trimmed.append(start...end) }
        }
        let tested = trimmed.reduce(0.0) { $0 + ($1.upperBound - $1.lowerBound) }

        func collect(_ samples: [Float]) -> [Float] {
            var out: [Float] = []
            for r in trimmed {
                let lo = min(samples.count, Int(r.lowerBound * rate))
                let hi = min(samples.count, Int(r.upperBound * rate))
                if hi > lo { out.append(contentsOf: samples[lo..<hi]) }
            }
            return out
        }

        let farLevel = AudioLevel.measure(collect(far)).rmsDB
        var nearLevel: Double?
        if let near {
            let picked = collect(near)
            if !picked.isEmpty { nearLevel = AudioLevel.measure(picked).rmsDB }
        }

        var problems: [String] = []
        if tested < minTestedSeconds {
            problems.append("the test tone was not played for at least 1 s")
        } else if farLevel >= maxFarRmsDB {
            problems.append(String(format: "far channel heard the app's own test tone at %.1f dBFS", farLevel))
        }
        return ExclusionReport(testedSeconds: tested, farRmsDB: farLevel, nearRmsDB: nearLevel, problems: problems)
    }
}
