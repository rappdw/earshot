import Testing
import EarshotCore

struct CaptureStreamTests {
    @Test func downmixMonoIsUnchanged() {
        #expect(Downmix.mono(interleaved: [0.1, 0.2, 0.3], channelCount: 1) == [0.1, 0.2, 0.3])
    }

    @Test func downmixAveragesStereo() {
        #expect(Downmix.mono(interleaved: [1, 0, 0.5, 0.5, -1, 1], channelCount: 2) == [0.5, 0.5, 0])
    }

    @Test func downmixDropsPartialFrame() {
        #expect(Downmix.mono(interleaved: [1, 1, 1, 1, 9], channelCount: 2) == [1, 1])
    }

    @Test func downmixZeroChannelsIsEmpty() {
        #expect(Downmix.mono(interleaved: [1, 2], channelCount: 0) == [])
    }

    @Test func averageUsesShortestLength() {
        #expect(Downmix.average([[1, 1, 1], [3, 3]]) == [2, 2])
        #expect(Downmix.average([]) == [])
        #expect(Downmix.average([[1, 2]]) == [1, 2])
    }

    private func none() -> CaptureTimeline.Placement { .init(zerosBefore: 0, dropFromStart: 0) }

    @Test func timelineFirstBufferNeedsNothing() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        #expect(t.place(sampleTime: 123_456, frameCount: 480) == none())
        #expect(t.gapCount == 0)
    }

    @Test func timelineContiguousNeedsNothing() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        #expect(t.place(sampleTime: 480, frameCount: 480) == none())
        #expect(t.place(sampleTime: 960, frameCount: 480) == none())
    }

    @Test func timelineSubFrameJitterIgnored() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        #expect(t.place(sampleTime: 480.4, frameCount: 480) == none())
        #expect(t.place(sampleTime: 959.7, frameCount: 480) == none())
        #expect(t.gapCount == 0)
        #expect(t.droppedFrames == 0)
    }

    @Test func timelineGapIsZeroFilled() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        let p = t.place(sampleTime: 1000, frameCount: 480)
        #expect(p == .init(zerosBefore: 520, dropFromStart: 0))
        #expect(t.gapCount == 1)
        #expect(t.filledFrames == 520)
        // expected moves on from the late buffer
        #expect(t.place(sampleTime: 1480, frameCount: 480) == none())
    }

    @Test func timelineOverlapDropsFromStart() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        let p = t.place(sampleTime: 400, frameCount: 480)
        #expect(p == .init(zerosBefore: 0, dropFromStart: 80))
        #expect(t.droppedFrames == 80)
    }

    @Test func timelineDropIsCappedAtFrameCount() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 10_000, frameCount: 480)
        let p = t.place(sampleTime: 0, frameCount: 480)
        #expect(p == .init(zerosBefore: 0, dropFromStart: 480))
    }

    @Test func timelineHugeGapIsCappedAsDiscontinuity() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        let p = t.place(sampleTime: 1_000_000, frameCount: 480)
        #expect(p == .init(zerosBefore: 1000, dropFromStart: 0))
        #expect(t.discontinuityCount == 1)
        #expect(t.gapCount == 1)
        #expect(t.filledFrames == 1000)
    }

    @Test func timelineNonFiniteTimeIsContiguous() {
        var t = CaptureTimeline(maxFillFrames: 1000)
        _ = t.place(sampleTime: 0, frameCount: 480)
        #expect(t.place(sampleTime: .nan, frameCount: 480) == none())
        #expect(t.place(sampleTime: 960, frameCount: 480) == none())
        #expect(t.gapCount == 0)
    }

    @Test func leadingFramesPositiveAfterReference() {
        // 20 ms after the reference at 16 kHz
        #expect(StartAlignment.leadingFrames(firstSampleNanos: 1_020_000_000, referenceNanos: 1_000_000_000,
                                             sampleRate: 16000) == 320)
    }

    @Test func leadingFramesNegativeBeforeReference() {
        #expect(StartAlignment.leadingFrames(firstSampleNanos: 980_000_000, referenceNanos: 1_000_000_000,
                                             sampleRate: 16000) == -320)
    }

    @Test func leadingFramesRounds() {
        // 0.5 frame at 1 kHz rounds away from zero, 0.4 down
        #expect(StartAlignment.leadingFrames(firstSampleNanos: 500_000, referenceNanos: 0, sampleRate: 1000) == 1)
        #expect(StartAlignment.leadingFrames(firstSampleNanos: 400_000, referenceNanos: 0, sampleRate: 1000) == 0)
    }

    @Test func adjustmentPrependsZerosOnce() {
        var a = LeadingAdjustment(frames: 3)
        #expect(a.apply([1, 2]) == [0, 0, 0, 1, 2])
        #expect(a.apply([3]) == [3])
    }

    @Test func adjustmentDropsAcrossCalls() {
        var a = LeadingAdjustment(frames: -5)
        #expect(a.apply([1, 2, 3]) == [])
        #expect(a.apply([4, 5, 6, 7]) == [6, 7])
        #expect(a.apply([8]) == [8])
    }

    @Test func adjustmentZeroPassesThrough() {
        var a = LeadingAdjustment(frames: 0)
        #expect(a.apply([1, 2]) == [1, 2])
    }
}
