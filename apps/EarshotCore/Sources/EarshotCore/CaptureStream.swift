import Foundation

public enum Downmix {
    /// Mean of each frame's channels. 1 channel -> input unchanged; a trailing partial
    /// frame is dropped; channelCount < 1 -> [].
    public static func mono(interleaved: [Float], channelCount: Int) -> [Float] {
        guard channelCount >= 1 else { return [] }
        if channelCount == 1 { return interleaved }
        let frames = interleaved.count / channelCount
        var out = [Float](repeating: 0, count: frames)
        let divisor = Float(channelCount)
        for f in 0..<frames {
            var sum: Float = 0
            let base = f * channelCount
            for c in 0..<channelCount { sum += interleaved[base + c] }
            out[f] = sum / divisor
        }
        return out
    }

    /// Element-wise mean of mono signals, length = shortest; [] -> [].
    public static func average(_ signals: [[Float]]) -> [Float] {
        guard let shortest = signals.map(\.count).min(), shortest > 0 else { return [] }
        if signals.count == 1 { return Array(signals[0].prefix(shortest)) }
        var out = [Float](repeating: 0, count: shortest)
        let divisor = Float(signals.count)
        for i in 0..<shortest {
            var sum: Float = 0
            for s in signals { sum += s[i] }
            out[i] = sum / divisor
        }
        return out
    }
}

/// Turns the sample times of IO buffers into zeros to insert or frames to drop,
/// so a skipped IO cycle does not shift the rest of the recording earlier.
public struct CaptureTimeline: Sendable {
    public struct Placement: Sendable, Equatable {
        public let zerosBefore: Int
        public let dropFromStart: Int

        public init(zerosBefore: Int, dropFromStart: Int) {
            self.zerosBefore = zerosBefore
            self.dropFromStart = dropFromStart
        }
    }

    private let maxFillFrames: Int
    private var expected: Double?

    public init(maxFillFrames: Int) {
        self.maxFillFrames = max(0, maxFillFrames)
    }

    public private(set) var gapCount: Int = 0
    public private(set) var filledFrames: Int = 0
    public private(set) var droppedFrames: Int = 0
    public private(set) var discontinuityCount: Int = 0

    public mutating func place(sampleTime: Double, frameCount: Int) -> Placement {
        let frames = max(0, frameCount)
        guard sampleTime.isFinite else {
            expected = expected.map { $0 + Double(frames) }
            return Placement(zerosBefore: 0, dropFromStart: 0)
        }
        let previousEnd = self.expected
        self.expected = sampleTime + Double(frames)
        guard let previousEnd else { return Placement(zerosBefore: 0, dropFromStart: 0) }
        let diff = sampleTime - previousEnd
        guard diff.isFinite, abs(diff) >= 1 else { return Placement(zerosBefore: 0, dropFromStart: 0) }
        if diff > 0 {
            gapCount += 1
            var zeros: Int
            if diff > Double(maxFillFrames) {
                zeros = maxFillFrames
                discontinuityCount += 1
            } else {
                zeros = Int(diff.rounded())
            }
            zeros = max(0, zeros)
            filledFrames += zeros
            return Placement(zerosBefore: zeros, dropFromStart: 0)
        }
        let drop = Int(min(-diff, Double(frames)).rounded())
        droppedFrames += drop
        return Placement(zerosBefore: 0, dropFromStart: drop)
    }
}

public enum StartAlignment {
    /// round((firstSampleNanos - referenceNanos) / 1e9 * sampleRate), signed:
    /// positive = zeros to put before, negative = frames to drop.
    public static func leadingFrames(firstSampleNanos: UInt64, referenceNanos: UInt64,
                                     sampleRate: Double) -> Int {
        let deltaNanos = Double(firstSampleNanos) - Double(referenceNanos)
        let frames = (deltaNanos / 1e9 * sampleRate).rounded()
        guard frames.isFinite else { return 0 }
        return Int(min(1e12, max(-1e12, frames)))
    }
}

public struct LeadingAdjustment: Sendable {
    private var zerosToAdd: Int
    private var framesToDrop: Int

    /// `frames` is signed, as `StartAlignment.leadingFrames` returns it.
    public init(frames: Int) {
        zerosToAdd = max(0, frames)
        framesToDrop = frames < 0 ? -frames : 0
    }

    /// First call with frames > 0 prepends that many zeros; frames < 0 drops that many
    /// samples across as many calls as it takes; afterwards passes through.
    public mutating func apply(_ samples: [Float]) -> [Float] {
        if zerosToAdd > 0 {
            let zeros = [Float](repeating: 0, count: zerosToAdd)
            zerosToAdd = 0
            return zeros + samples
        }
        if framesToDrop > 0 {
            let n = min(framesToDrop, samples.count)
            framesToDrop -= n
            return Array(samples.dropFirst(n))
        }
        return samples
    }
}
