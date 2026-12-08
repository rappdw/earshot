import Foundation
import EarshotCore

/// Generated call signals for the referee tests: a remote side that plays out
/// of the speakers, a local side that talks, the echo of the first into the
/// microphone, and the scoring of the referee's answer. Deterministic.
enum CallSignals {
    static let rate = 16_000

    struct Turn {
        let start: Double
        let end: Double
        let isRemote: Bool
    }

    /// remote 0-8, local 9-15, remote 16-26, local 27-33, remote 34-46,
    /// local 47-53, remote 54-64, local 65-70.
    static let seventySeconds: [Turn] = [
        Turn(start: 0, end: 8, isRemote: true), Turn(start: 9, end: 15, isRemote: false),
        Turn(start: 16, end: 26, isRemote: true), Turn(start: 27, end: 33, isRemote: false),
        Turn(start: 34, end: 46, isRemote: true), Turn(start: 47, end: 53, isRemote: false),
        Turn(start: 54, end: 64, isRemote: true), Turn(start: 65, end: 70, isRemote: false),
    ]

    /// Remote 8 s, gap 1 s, local 6 s, gap 1 s, repeated over `seconds`.
    static func alternating(seconds: Double) -> [Turn] {
        var turns: [Turn] = []
        var t = 0.0
        while t + 8 <= seconds {
            turns.append(Turn(start: t, end: t + 8, isRemote: true))
            t += 9
            if t + 6 <= seconds {
                turns.append(Turn(start: t, end: t + 6, isRemote: false))
                t += 7
            }
        }
        return turns
    }

    /// A small LCG for the syllable lengths, uniform in [0, 1).
    private struct Uniform {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    /// Low-passed noise in syllables, scaled by 3.0; and the syllable envelope (0 in gaps).
    static func speech(seconds: Double, seed: UInt64) -> (samples: [Float], envelope: [Float]) {
        let count = Int((seconds * Double(rate)).rounded())
        let noise = SyntheticAudio.noise(amp: 1.0, count: count, seed: seed)
        var uniform = Uniform(state: seed &* 0x9E37_79B9_7F4A_7C15 &+ 12345)
        var envelope = [Float](repeating: 0, count: count)
        var position = 0
        while position < count {
            let length = Int((0.12 + 0.16 * uniform.next()) * Double(rate))
            for k in 0..<length where position + k < count {
                envelope[position + k] = Float(sin(Double.pi * Double(k) / Double(length)))
            }
            position += length + Int((0.04 + 0.08 * uniform.next()) * Double(rate))
        }
        var samples = [Float](repeating: 0, count: count)
        var previous: Float = 0
        for i in 0..<count {
            previous = 0.75 * previous + 0.25 * noise[i]
            samples[i] = previous * envelope[i] * 3.0
        }
        return (samples, envelope)
    }

    struct Rendered {
        let callAudio: [Float]
        let microphone: [Float]
        /// The local side's syllable envelope, for choosing the loud frames.
        let localEnvelope: [Float]
    }

    /// The echo filter: 0.5, 0.3, 0.15 then taps at 25, 50, 80, 120, 170 and 230 ms.
    private static let taps: [(offset: Int, gain: Float)] = [
        (0, 0.5), (1, 0.3), (2, 0.15), (400, 0.35), (800, 0.25), (1280, 0.18),
        (1920, 0.12), (2720, 0.08), (3680, 0.05),
    ]

    /// `echo` false is headphones. `gain` gives the echo's level at a time in seconds.
    static func render(turns: [Turn], seconds: Double, delaySamples: Int, echo: Bool = true,
                       gain: (Double) -> Double = { _ in 1.0 }) -> Rendered {
        let count = Int((seconds * Double(rate)).rounded())
        let remote = speech(seconds: seconds, seed: 11)
        let local = speech(seconds: seconds, seed: 29)
        var far = SyntheticAudio.noise(amp: 1e-4, count: count, seed: 3)
        var mic = SyntheticAudio.noise(amp: 5e-4, count: count, seed: 5)
        var localEnvelope = [Float](repeating: 0, count: count)
        for turn in turns {
            let from = Int(turn.start * Double(rate))
            let to = min(count, Int(turn.end * Double(rate)))
            for i in from..<to {
                if turn.isRemote {
                    far[i] += remote.samples[i]
                } else {
                    mic[i] += local.samples[i]
                    localEnvelope[i] = local.envelope[i]
                }
            }
        }
        if echo {
            for n in 0..<count {
                var total: Float = 0
                for tap in taps where n - tap.offset >= 0 { total += tap.gain * far[n - tap.offset] }
                let at = n + delaySamples
                if at < count { mic[at] += Float(gain(Double(at) / Double(rate))) * total }
            }
        }
        return Rendered(callAudio: far, microphone: mic, localEnvelope: localEnvelope)
    }

    static func evidence(_ signal: Rendered) -> LocalEvidence? {
        var call = BandPowerMeter()
        call.add(signal.callAudio)
        var microphone = BandPowerMeter()
        microphone.add(signal.microphone)
        return CallReferee.localEvidence(callAudio: call.finish(), microphone: microphone.finish())
    }

    /// Frame t's time, as the scoring reads it.
    static func frameTime(_ t: Int) -> Double { Double(t) * 0.016 + 0.016 }

    /// Per remote turn: the fraction of its frames that are not local.
    static func remoteScores(_ turns: [Turn], _ evidence: LocalEvidence) -> [Double] {
        turns.filter(\.isRemote).map { turn in
            var total = 0, notLocal = 0
            for (t, flag) in evidence.frames.enumerated() {
                let time = frameTime(t)
                guard time >= turn.start + 0.2, time <= turn.end - 0.1 else { continue }
                total += 1
                if !flag { notLocal += 1 }
            }
            return total == 0 ? 0 : Double(notLocal) / Double(total)
        }
    }

    /// Per local turn: the fraction of its loud frames that are local.
    static func localScores(_ turns: [Turn], _ signal: Rendered, _ evidence: LocalEvidence) -> [Double] {
        turns.filter { !$0.isRemote }.map { turn in
            var total = 0, local = 0
            for (t, flag) in evidence.frames.enumerated() {
                let time = frameTime(t)
                guard time >= turn.start + 0.2, time <= turn.end - 0.1 else { continue }
                let sample = min(signal.localEnvelope.count - 1, Int(time * Double(rate)))
                guard signal.localEnvelope[sample] > 0.5 else { continue }
                total += 1
                if flag { local += 1 }
            }
            return total == 0 ? 0 : Double(local) / Double(total)
        }
    }
}
