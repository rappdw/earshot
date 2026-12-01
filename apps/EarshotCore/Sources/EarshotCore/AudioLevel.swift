import Foundation

/// A level in dBFS. Pure arithmetic, so the debug meters are testable.
public struct AudioLevel: Sendable, Equatable {
    public static let floorDB: Double = -100

    public var rmsDB: Double
    public var peakDB: Double

    public init(rmsDB: Double, peakDB: Double) {
        self.rmsDB = rmsDB
        self.peakDB = peakDB
    }

    public static let silent = AudioLevel(rmsDB: floorDB, peakDB: floorDB)

    /// 20*log10(amplitude), clamped below at floorDB; 0 or non-finite -> floorDB.
    public static func dB(amplitude: Double) -> Double {
        guard amplitude.isFinite, amplitude > 0 else { return floorDB }
        return max(floorDB, 20 * log10(amplitude))
    }

    /// RMS and peak over `samples`; non-finite samples count as 0; empty -> silent.
    public static func measure(_ samples: [Float]) -> AudioLevel {
        var acc = LevelAccumulator()
        acc.add(samples)
        return acc.take()
    }

    /// Position of `dB` on a meter spanning `rangeDB`...0 dB, clamped to 0...1.
    public static func meterFraction(_ dB: Double, rangeDB: Double = -60) -> Double {
        guard dB.isFinite, rangeDB < 0 else { return 0 }
        return min(1, max(0, (dB - rangeDB) / -rangeDB))
    }
}

public struct LevelAccumulator: Sendable {
    private var sumSquares: Double = 0
    private var count: Int = 0
    private var peak: Double = 0

    public init() {}

    public mutating func add(_ samples: [Float]) {
        for s in samples {
            let v = s.isFinite ? Double(s) : 0
            sumSquares += v * v
            peak = max(peak, abs(v))
        }
        count += samples.count
    }

    /// Each sample as Float(sample) / 32768.
    public mutating func add(pcm16 samples: [Int16]) {
        for s in samples {
            let v = Double(s) / 32768
            sumSquares += v * v
            peak = max(peak, abs(v))
        }
        count += samples.count
    }

    /// Level over everything added since the last take (silent if nothing), then resets.
    public mutating func take() -> AudioLevel {
        defer { sumSquares = 0; count = 0; peak = 0 }
        guard count > 0 else { return .silent }
        let rms = (sumSquares / Double(count)).squareRoot()
        return AudioLevel(rmsDB: AudioLevel.dB(amplitude: rms), peakDB: AudioLevel.dB(amplitude: peak))
    }
}

/// Counts runs of samples that are exactly 0.0, to catch a tap that goes dead
/// while audio is playing.
public struct SilenceRunTracker: Sendable {
    private let sampleRate: Double
    private let thresholdSamples: Double
    private var currentRun: Int = 0
    private var longest: Int = 0
    private var completedLongRuns: Int = 0

    public init(sampleRate: Double, reportRunsLongerThan seconds: Double = 2) {
        self.sampleRate = sampleRate
        self.thresholdSamples = seconds * sampleRate
    }

    public mutating func add(_ samples: [Float]) {
        for s in samples {
            if s == 0 {
                currentRun += 1
                longest = max(longest, currentRun)
            } else {
                endRun()
            }
        }
    }

    private mutating func endRun() {
        if Double(currentRun) > thresholdSamples { completedLongRuns += 1 }
        currentRun = 0
    }

    /// The longest run of samples exactly 0.0, in seconds.
    public var longestRunSeconds: Double { sampleRate > 0 ? Double(longest) / sampleRate : 0 }

    /// Completed runs and the current run, when longer than the threshold.
    public var longRunCount: Int { completedLongRuns + (Double(currentRun) > thresholdSamples ? 1 : 0) }
}
