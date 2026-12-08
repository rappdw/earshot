import Foundation
import Testing
import EarshotCore

struct CallAudioAnalysisTests {
    private static let mic = URL(fileURLWithPath: "/meeting/near_me.flac")
    private static let call = URL(fileURLWithPath: "/meeting/far_remote.flac")

    private func tone(_ amplitude: Float, count: Int) -> [Float] {
        (0..<count).map { amplitude * Float(sin(Double($0) * 0.3)) }
    }

    private func analyse(_ mic: [Float], _ call: [Float], fake: FakeCallAudio? = nil) -> CallAudioAnalysis {
        let reader = fake ?? FakeCallAudio(.samples(["near_me.flac": mic, "far_remote.flac": call]))
        return CallAudioAnalysis.analyse(microphone: Self.mic, callAudio: Self.call, reader: reader)
    }

    // MARK: Silence

    @Test func silentMicrophoneReasonNoSignal() {
        #expect(CallSilence.microphoneReason(microphonePeak: 0, callAudioPeak: 0.5) == "silent (no signal)")
        let result = analyse([Float](repeating: 0, count: 2_000), tone(0.5, count: 2_000))
        #expect(result.microphoneSilence == "silent (no signal)")
        #expect(result.local == nil)
    }

    @Test func silentMicrophoneReasonPeak() {
        #expect(CallSilence.roundedDBFS(10.0 / 32768) == -70.3)
        #expect(CallSilence.microphoneReason(microphonePeak: 10.0 / 32768, callAudioPeak: 0.5) == "silent (peak -70.3 dB)")
        #expect(CallSilence.microphoneReason(microphonePeak: 3.0 / 32768, callAudioPeak: 0.5) == "silent (peak -80.8 dB)")
        // Exactly -70.0 is silent: the rounding is to one decimal.
        let atLimit = pow(10.0, -70.0 / 20.0)
        #expect(CallSilence.microphoneReason(microphonePeak: atLimit, callAudioPeak: 0.5) == "silent (peak -70.0 dB)")
        var samples = [Float](repeating: 0, count: 2_000)
        samples[500] = -10.0 / 32768
        #expect(analyse(samples, tone(0.5, count: 2_000)).microphoneSilence == "silent (peak -70.3 dB)")
    }

    @Test func microphoneJustAboveIsNotSilent() {
        #expect(CallSilence.roundedDBFS(11.0 / 32768) == -69.5)
        #expect(CallSilence.microphoneReason(microphonePeak: 11.0 / 32768, callAudioPeak: 0.5) == nil)
        var samples = [Float](repeating: 0, count: 2_000)
        samples[10] = 11.0 / 32768
        #expect(analyse(samples, tone(0.5, count: 2_000)).microphoneSilence == nil)
    }

    @Test func bothSilentIsNotMicrophoneSilence() {
        #expect(CallSilence.microphoneReason(microphonePeak: 0, callAudioPeak: 0) == nil)
        #expect(CallSilence.microphoneReason(microphonePeak: 10.0 / 32768, callAudioPeak: 10.0 / 32768) == nil)
        #expect(CallSilence.microphoneReason(microphonePeak: 0, callAudioPeak: 5.0 / 32768) == nil)
        #expect(analyse([Float](repeating: 0, count: 2_000), [Float](repeating: 0, count: 2_000))
                == CallAudioAnalysis(microphoneSilence: nil, local: nil))
        #expect(CallSilence.roundedDBFS(0) == nil)
    }

    @Test func onlyTheFirst300sCount() {
        var meter = ChannelPeakMeter()
        meter.add([Float](repeating: 0.0001, count: ChannelPeakMeter.measuredSamples))
        meter.add([0.9])
        #expect(CallSilence.microphoneReason(microphonePeak: meter.peak, callAudioPeak: 0.5) != nil)
    }

    // MARK: Reading

    @Test func unreadableMicrophoneIsNotAnalysed() {
        let fake = FakeCallAudio(.fail(names: ["near_me.flac"], onPass: nil))
        #expect(analyse([], [], fake: fake) == .notAnalysed)
        let late = FakeCallAudio(.fail(names: ["near_me.flac"], onPass: 1))
        // The names are not on disk: bytes mode cannot read them either.
        #expect(analyse([], [], fake: late) == .notAnalysed)
    }

    @Test func unreadableCallAudioIsNotAnalysed() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mic = dir.appendingPathComponent("near_me.flac"), call = dir.appendingPathComponent("far_remote.flac")
        try Data(repeating: 9, count: 4_000).write(to: mic)
        try Data(repeating: 9, count: 4_000).write(to: call)
        for onPass in [nil, 1] as [Int?] {
            let fake = FakeCallAudio(.fail(names: ["far_remote.flac"], onPass: onPass))
            let result = CallAudioAnalysis.analyse(microphone: mic, callAudio: call, reader: fake)
            #expect(result == .notAnalysed)
        }
        #expect(CallAudioAnalysis.analyse(microphone: mic, callAudio: call, reader: NoCallAudioReader()) == .notAnalysed)
    }

    @Test func eachFileIsReadOnce() throws {
        let fake = FakeCallAudio(.samples(["near_me.flac": tone(0.2, count: 60_000), "far_remote.flac": tone(0.2, count: 60_000)]))
        _ = analyse([], [], fake: fake)
        #expect(fake.opened == ["near_me.flac", "far_remote.flac"])
    }

    @Test func tooShortHasNoEvidence() {
        let short = analyse(tone(0.2, count: 51_200), tone(0.2, count: 51_200))   // 199 frames
        #expect(short == CallAudioAnalysis(microphoneSilence: nil, local: nil))
        let enough = analyse(tone(0.2, count: 51_456), tone(0.2, count: 51_456))   // 200 frames
        #expect(enough.local?.frames.count == 200)
        #expect(enough.microphoneSilence == nil)
    }

    @Test func silentMicrophoneSkipsTheReferee() {
        let result = analyse([Float](repeating: 0, count: 60_000), tone(0.4, count: 60_000))
        #expect(result.microphoneSilence == "silent (no signal)")
        #expect(result.local == nil)
    }
}
