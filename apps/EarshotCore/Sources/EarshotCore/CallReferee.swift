import Foundation

/// Band powers of one channel: bands[b][t] for b in 0..<16, t in 0..<frameCount.
public struct BandPowers: Sendable, Equatable {
    public let frameCount: Int
    public let bands: [[Double]]

    public init(frameCount: Int, bands: [[Double]]) {
        self.frameCount = frameCount
        self.bands = bands
    }
}

/// A 512-point radix-2 transform with precomputed twiddles and bit reversal.
private enum FFT512 {
    static let size = 512
    static let reversed: [Int] = (0..<512).map { index in
        var result = 0
        var rest = index
        for _ in 0..<9 {
            result = (result << 1) | (rest & 1)
            rest >>= 1
        }
        return result
    }
    static let cosines: [Double] = (0..<256).map { cos(2.0 * Double.pi * Double($0) / 512.0) }
    static let sines: [Double] = (0..<256).map { -sin(2.0 * Double.pi * Double($0) / 512.0) }

    /// The DFT of `input` (512 real samples) into re and im (512 each).
    static func transform(_ input: UnsafePointer<Double>, re: UnsafeMutablePointer<Double>,
                          im: UnsafeMutablePointer<Double>) {
        reversed.withUnsafeBufferPointer { order in
            for i in 0..<size {
                re[i] = input[order[i]]
                im[i] = 0
            }
        }
        cosines.withUnsafeBufferPointer { cosine in
            sines.withUnsafeBufferPointer { sine in
                var half = 1
                while half < size {
                    let step = size / (half * 2)
                    var start = 0
                    while start < size {
                        for k in 0..<half {
                            let wr = cosine[k * step]
                            let wi = sine[k * step]
                            let i = start + k
                            let j = i + half
                            let tr = re[j] * wr - im[j] * wi
                            let ti = re[j] * wi + im[j] * wr
                            re[j] = re[i] - tr
                            im[j] = im[i] - ti
                            re[i] += tr
                            im[i] += ti
                        }
                        start += half * 2
                    }
                    half *= 2
                }
            }
        }
    }
}

/// Streaming STFT. Frame t covers samples t*256 ..< t*256+512 of everything added.
public struct BandPowerMeter: Sendable {
    private var pending: [Double] = []
    private var head = 0
    private var bands: [[Double]] = Array(repeating: [], count: CallReferee.bandCount)
    private var frames = 0

    public init() {}

    public mutating func add(_ samples: [Float]) {
        pending.reserveCapacity(pending.count + samples.count)
        for sample in samples { pending.append(sample.isFinite ? Double(sample) : 0) }

        var windowed = [Double](repeating: 0, count: CallReferee.fftSize)
        var re = [Double](repeating: 0, count: CallReferee.fftSize)
        var im = [Double](repeating: 0, count: CallReferee.fftSize)
        var sums = [Double](repeating: 0, count: CallReferee.bandCount)
        let window = CallReferee.window
        let edges = CallReferee.bandEdges
        while pending.count - head >= CallReferee.fftSize {
            pending.withUnsafeBufferPointer { source in
                for i in 0..<CallReferee.fftSize { windowed[i] = source[head + i] * window[i] }
            }
            windowed.withUnsafeBufferPointer { input in
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { m in
                        guard let inBase = input.baseAddress, let rBase = r.baseAddress,
                              let mBase = m.baseAddress else { return }
                        FFT512.transform(inBase, re: rBase, im: mBase)
                        for b in 0..<CallReferee.bandCount {
                            var total = 0.0
                            for f in edges[b]..<edges[b + 1] { total += rBase[f] * rBase[f] + mBase[f] * mBase[f] }
                            sums[b] = total
                        }
                    }
                }
            }
            for b in 0..<CallReferee.bandCount { bands[b].append(sums[b]) }
            frames += 1
            head += CallReferee.hop
        }
        if head >= 65_536 {
            pending.removeFirst(head)
            head = 0
        }
    }

    /// frameCount = samples < 512 ? 0 : 1 + (samples - 512) / 256 (integer division).
    public func finish() -> BandPowers {
        BandPowers(frameCount: frames, bands: bands)
    }
}

public enum CallReferee {
    public static let sampleRate = 16_000, fftSize = 512, hop = 256, bandCount = 16
    public static let bandEdges = [5, 9, 13, 19, 25, 32, 40, 49, 59, 72, 85, 101, 120, 141, 165, 192, 224]
    public static let taps = 24, lead = 2, blockFrames = 3_750, minActiveFrames = 300
    public static let smooth = 12, loudOverFloor = 10.0, localOverEcho = 6.3
    public static let lagRange = -10...40, minLagOverlap = 100
    public static let fitRounds = 3, nnlsSweeps = 60, refitFactor = 4.0
    /// Below this many frames (min of the two channels) there is no evidence.
    public static let minimumFrames = 200

    /// w[k] = 0.5 - 0.5 * cos(2πk / 511), k = 0..<512.
    public static let window: [Double] = (0..<512).map { 0.5 - 0.5 * cos(2.0 * Double.pi * Double($0) / 511.0) }

    /// |DFT|² of a 512-sample frame (already windowed), bins 0...256.
    public static func power(_ frame: [Double]) -> [Double] {
        precondition(frame.count == fftSize, "a frame is 512 samples")
        var re = [Double](repeating: 0, count: fftSize)
        var im = [Double](repeating: 0, count: fftSize)
        frame.withUnsafeBufferPointer { input in
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { m in
                    if let a = input.baseAddress, let b = r.baseAddress, let c = m.baseAddress {
                        FFT512.transform(a, re: b, im: c)
                    }
                }
            }
        }
        return (0...(fftSize / 2)).map { re[$0] * re[$0] + im[$0] * im[$0] }
    }

    /// numpy's default (linear) percentile; q in 0...100; values non-empty.
    public static func percentile(_ values: [Double], _ q: Double) -> Double {
        let sorted = values.sorted()
        let position = q / 100.0 * Double(sorted.count - 1)
        let low = Int(position.rounded(.down))
        let high = min(low + 1, sorted.count - 1)
        let t = position - Double(low)
        let a = sorted[low], b = sorted[high]
        return t >= 0.5 ? b - (b - a) * (1 - t) : a + (b - a) * t
    }

    /// numpy convolve(v, ones(12)/12, "same"): out[i] is the sum of v[i-6] ... v[i+5]
    /// (zeros outside) divided by 12.
    public static func movingAverage(_ values: [Double]) -> [Double] {
        let n = values.count
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var total = 0.0
            for j in max(0, i - smooth / 2)...min(n - 1, i + smooth / 2 - 1) { total += values[j] }
            out[i] = total / Double(smooth)
        }
        return out
    }

    /// The reference's bulk_lag over the first n frames of each.
    public static func bulkLag(callAudio: BandPowers, microphone: BandPowers, frames n: Int) -> Int {
        func envelope(_ powers: BandPowers) -> [Double] {
            var out = [Double](repeating: 0, count: n)
            for t in 0..<n {
                var total = 0.0
                for b in 0..<bandCount { total += powers.bands[b][t] }
                out[t] = log10(total + 1e-12)
            }
            let mean = out.reduce(0, +) / Double(max(n, 1))
            return out.map { $0 - mean }
        }
        let a = envelope(callAudio)
        let b = envelope(microphone)
        var best = 0
        var bestCorrelation = -2.0
        for lag in lagRange {
            if n - abs(lag) < minLagOverlap { continue }
            let xs: ArraySlice<Double>
            let ys: ArraySlice<Double>
            if lag >= 0 {
                xs = a[0..<(n - lag)]
                ys = b[lag..<n]
            } else {
                xs = a[(-lag)..<n]
                ys = b[0..<(n + lag)]
            }
            if xs.count < minLagOverlap { continue }
            var dot = 0.0, xx = 0.0, yy = 0.0
            for (x, y) in zip(xs, ys) {
                dot += x * y
                xx += x * x
                yy += y * y
            }
            let c = dot / (xx.squareRoot() * yy.squareRoot() + 1e-12)
            if c > bestCorrelation {
                best = lag
                bestCorrelation = c
            }
        }
        return best
    }

    /// The reference's nnls on a size x size row-major Gram matrix.
    public static func nnls(gram: [Double], rhs: [Double], size: Int, sweeps: Int = 60) -> [Double] {
        var g = [Double](repeating: 0, count: size)
        var d = (0..<size).map { gram[$0 * size + $0] }
        for k in 0..<size where d[k] <= 0 { d[k] = 1e-30 }
        for _ in 0..<sweeps {
            for k in 0..<size {
                var dot = 0.0
                for l in 0..<size { dot += gram[k * size + l] * g[l] }
                let r = rhs[k] - dot + gram[k * size + k] * g[k]
                g[k] = max(0.0, r / d[k])
            }
        }
        return g
    }

    // MARK: Echo model

    /// X[t][k] = column[t - (lag0 + k)], 0 outside the recording.
    @inline(__always)
    private static func fillRow(_ t: Int, lag0: Int, column: UnsafeBufferPointer<Double>,
                                into row: UnsafeMutablePointer<Double>) {
        let n = column.count
        for k in 0..<taps {
            let index = t - (lag0 + k)
            row[k] = (index >= 0 && index < n) ? column[index] : 0
        }
    }

    /// Echo weights for one band over frames `range`; rows index the whole recording.
    private static func fit(range: Range<Int>, column: [Double], lag0: Int, y: [Double],
                            active: [Bool], floor: Double) -> [Double] {
        var keep = Array(active[range])
        var g = [Double](repeating: 0, count: taps)
        var row = [Double](repeating: 0, count: taps)
        column.withUnsafeBufferPointer { col in
            row.withUnsafeMutableBufferPointer { rowBuffer in
                guard let rowBase = rowBuffer.baseAddress else { return }
                for round in 0..<fitRounds {
                    var kept = 0
                    for flag in keep where flag { kept += 1 }
                    if kept < 4 * taps { break }
                    var gram = [Double](repeating: 0, count: taps * taps)
                    var rhs = [Double](repeating: 0, count: taps)
                    gram.withUnsafeMutableBufferPointer { gramBuffer in
                        guard let gramBase = gramBuffer.baseAddress else { return }
                        for (i, t) in range.enumerated() where keep[i] {
                            fillRow(t, lag0: lag0, column: col, into: rowBase)
                            let yt = y[t]
                            for p in 0..<taps {
                                let rp = rowBase[p]
                                if rp == 0 { continue }
                                rhs[p] += rp * yt
                                for q in p..<taps { gramBase[p * taps + q] += rp * rowBase[q] }
                            }
                        }
                        for p in 0..<taps {
                            for q in 0..<p { gramBase[p * taps + q] = gramBase[q * taps + p] }
                        }
                    }
                    g = nnls(gram: gram, rhs: rhs, size: taps, sweeps: nnlsSweeps)
                    if round == fitRounds - 1 { break }
                    for (i, t) in range.enumerated() {
                        fillRow(t, lag0: lag0, column: col, into: rowBase)
                        var predicted = 0.0
                        for k in 0..<taps { predicted += rowBase[k] * g[k] }
                        keep[i] = active[t] && y[t] <= refitFactor * predicted + refitFactor * floor
                    }
                }
            }
        }
        return g
    }

    /// The reference's local_evidence; nil when min(frameCount) < minimumFrames.
    public static func localEvidence(callAudio: BandPowers, microphone: BandPowers) -> LocalEvidence? {
        let n = min(callAudio.frameCount, microphone.frameCount)
        if n < minimumFrames { return nil }
        let lag0 = bulkLag(callAudio: callAudio, microphone: microphone, frames: n) - lead

        var broadband = [Double](repeating: 0, count: n)
        for b in 0..<bandCount {
            for t in 0..<n { broadband[t] += callAudio.bands[b][t] }
        }
        let activeThreshold = max(percentile(broadband, 10) * 10.0, percentile(broadband, 99) * 1e-4)
        let farActive = broadband.map { $0 > activeThreshold }
        var activePrefix = [Int](repeating: 0, count: n + 1)
        for t in 0..<n { activePrefix[t + 1] = activePrefix[t] + (farActive[t] ? 1 : 0) }

        var floors = [Double](repeating: 0, count: bandCount)
        for b in 0..<bandCount { floors[b] = percentile(Array(microphone.bands[b][0..<n]), 10) }

        var echo = [Double](repeating: 0, count: n)
        var noise = [Double](repeating: 0, count: n)
        var row = [Double](repeating: 0, count: taps)
        for b in 0..<bandCount {
            let column = Array(callAudio.bands[b][0..<n])
            let floor = floors[b]
            var y = [Double](repeating: 0, count: n)
            for t in 0..<n {
                y[t] = max(microphone.bands[b][t] - floor, 0.0)
                noise[t] += y[t]
            }
            var act = [Bool](repeating: false, count: n)
            column.withUnsafeBufferPointer { col in
                row.withUnsafeMutableBufferPointer { rowBuffer in
                    guard let rowBase = rowBuffer.baseAddress else { return }
                    for t in 0..<n {
                        fillRow(t, lag0: lag0, column: col, into: rowBase)
                        var total = 0.0
                        for k in 0..<taps { total += rowBase[k] }
                        act[t] = total > 0
                    }
                }
            }
            let gAll = fit(range: 0..<n, column: column, lag0: lag0, y: y, active: act, floor: floor)
            var s = 0
            while s < n {
                let e = min(n, s + blockFrames)
                let ws = max(0, s - blockFrames)
                let we = min(n, e + blockFrames)
                var g = gAll
                if activePrefix[we] - activePrefix[ws] >= minActiveFrames {
                    g = fit(range: ws..<we, column: column, lag0: lag0, y: y, active: act, floor: floor)
                    if !g.contains(where: { $0 != 0 }) { g = gAll }
                }
                column.withUnsafeBufferPointer { col in
                    row.withUnsafeMutableBufferPointer { rowBuffer in
                        guard let rowBase = rowBuffer.baseAddress else { return }
                        for t in s..<e {
                            fillRow(t, lag0: lag0, column: col, into: rowBase)
                            var predicted = 0.0
                            for k in 0..<taps { predicted += rowBase[k] * g[k] }
                            echo[t] += predicted
                        }
                    }
                }
                s = e
            }
        }

        let smoothedNoise = movingAverage(noise)
        let smoothedEcho = movingAverage(echo)
        let floorTotal = floors.reduce(0, +)
        var flags = [Bool](repeating: false, count: n)
        for t in 0..<n {
            flags[t] = smoothedNoise[t] > loudOverFloor * floorTotal && smoothedNoise[t] > localOverEcho * smoothedEcho[t]
        }
        return LocalEvidence(frames: flags)
    }
}

/// The peak of the first 300 s (4,800,000 samples) added.
public struct ChannelPeakMeter: Sendable {
    public static let measuredSamples = 4_800_000

    private var seen = 0
    private var largest = 0.0

    public init() {}

    public mutating func add(_ samples: [Float]) {
        guard seen < Self.measuredSamples else { return }
        let take = min(samples.count, Self.measuredSamples - seen)
        for i in 0..<take {
            let v = samples[i]
            if v.isFinite { largest = max(largest, Double(abs(v))) }
        }
        seen += take
    }

    /// max |s| over the measured samples (non-finite counts as 0); 0 when none.
    public var peak: Double { largest }
}

public enum CallSilence {
    /// earmark's silence level, in dBFS.
    static let silentDB = -70.0

    /// (AudioLevel.dB(amplitude: peak) * 10).rounded() / 10; nil when peak <= 0.
    public static func roundedDBFS(_ peak: Double) -> Double? {
        guard peak > 0 else { return nil }
        return (AudioLevel.dB(amplitude: peak) * 10).rounded() / 10
    }

    /// earmark's skip reason for the microphone, or nil when it is not silent by
    /// contract section 14: silent when its rounded peak is <= -70.0 (or it is all zero)
    /// AND the call audio's rounded peak is > -70.0.
    /// "silent (no signal)" for an all-zero microphone, else "silent (peak %.1f dB)".
    public static func microphoneReason(microphonePeak: Double, callAudioPeak: Double) -> String? {
        guard let other = roundedDBFS(callAudioPeak), other > silentDB else { return nil }
        guard let own = roundedDBFS(microphonePeak) else { return "silent (no signal)" }
        guard own <= silentDB else { return nil }
        return String(format: "silent (peak %.1f dB)", own)
    }
}

public struct CallAudioAnalysis: Sendable, Equatable {
    /// CallSilence.microphoneReason, or nil (also when a file could not be read).
    public var microphoneSilence: String?
    /// nil when a file could not be read or is too short (minimumFrames).
    public var local: LocalEvidence?

    public init(microphoneSilence: String?, local: LocalEvidence?) {
        self.microphoneSilence = microphoneSilence
        self.local = local
    }

    public static let notAnalysed = CallAudioAnalysis(microphoneSilence: nil, local: nil)

    private static func measure(_ url: URL, reader: any CallAudioReading) throws -> (BandPowers, Double) {
        let stream = try reader.open(url)
        var bands = BandPowerMeter()
        var peak = ChannelPeakMeter()
        while let chunk = try stream.next() {
            bands.add(chunk)
            peak.add(chunk)
        }
        return (bands.finish(), peak.peak)
    }

    /// Reads the microphone file, then the call-audio file, each once, through
    /// `reader`, feeding BandPowerMeter and ChannelPeakMeter. Any throw gives
    /// notAnalysed. When microphoneSilence is non-nil, local is not computed
    /// (nil). Never throws.
    public static func analyse(microphone: URL, callAudio: URL, reader: any CallAudioReading) -> CallAudioAnalysis {
        do {
            let (microphoneBands, microphonePeak) = try measure(microphone, reader: reader)
            let (callBands, callPeak) = try measure(callAudio, reader: reader)
            if let reason = CallSilence.microphoneReason(microphonePeak: microphonePeak, callAudioPeak: callPeak) {
                return CallAudioAnalysis(microphoneSilence: reason, local: nil)
            }
            return CallAudioAnalysis(
                microphoneSilence: nil,
                local: CallReferee.localEvidence(callAudio: callBands, microphone: microphoneBands))
        } catch {
            return .notAnalysed
        }
    }
}
