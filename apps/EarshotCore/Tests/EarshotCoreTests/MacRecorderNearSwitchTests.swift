import Foundation
import Testing
import EarshotCore

struct MacRecorderNearSwitchTests {
    private func samples(_ value: Int16, _ count: Int) -> [Int16] { [Int16](repeating: value, count: count) }

    private func read(_ folder: MeetingFolder, _ name: String) throws -> [Int16] {
        let bytes = try #require(WAVBytes(try Data(contentsOf: folder.fileURL(name))))
        return bytes.samples
    }

    private func start(_ h: MacRecorderHarness) throws {
        _ = try h.recorder.start(h.request())
    }

    private func stop(_ h: MacRecorderHarness) throws -> MeetingFolder {
        guard case .saved(let folder, _, _, _) = h.recorder.stop() else {
            Issue.record("expected a saved recording")
            throw FakeInputError()
        }
        return folder
    }

    @Test func gapIsFilledWithZeros() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 3_200), channel: .near)
        h.recorder.append(samples(7, 3_300), channel: .far)
        h.recorder.nearSourceChanged(gapFrames: 160)
        h.recorder.append(samples(2000, 3_000), channel: .near)
        let folder = try stop(h)
        let near = try read(folder, "near_me.wav")
        #expect(near == samples(1000, 3_200) + samples(0, 160) + samples(2000, 3_000))
        #expect(near.count == 6_360)
    }

    @Test func overlapDropsNewSamples() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 3_200), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: -160)
        h.recorder.append(samples(2000, 3_000), channel: .near)
        let folder = try stop(h)
        #expect(try read(folder, "near_me.wav") == samples(1000, 3_200) + samples(2000, 2_840))
    }

    @Test func dropSpansBatches() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 100), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: -1_600)
        h.recorder.append(samples(2000, 1_000), channel: .near)
        h.recorder.append(samples(3000, 1_000), channel: .near)
        h.recorder.append(samples(4000, 500), channel: .near)
        let folder = try stop(h)
        #expect(try read(folder, "near_me.wav") == samples(1000, 100) + samples(3000, 400) + samples(4000, 500))
    }

    @Test func earlierNearAudioUnchanged() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        let before = sineSamples(seconds: 2)
        for chunk in stride(from: 0, to: before.count, by: 1_600) {
            h.recorder.append(Array(before[chunk..<min(before.count, chunk + 1_600)]), channel: .near)
        }
        h.recorder.nearSourceChanged(gapFrames: 800)
        h.recorder.append(samples(2000, 1_600), channel: .near)
        let folder = try stop(h)
        let near = try read(folder, "near_me.wav")
        #expect(Array(near.prefix(before.count)) == before)
        #expect(near.count == before.count + 800 + 1_600)
    }

    @Test func farUnaffected() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        let far = sineSamples(seconds: 3)
        h.recorder.append(Array(far[0..<16_000]), channel: .far)
        h.recorder.append(samples(1000, 16_000), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: 5_000)
        h.recorder.append(Array(far[16_000..<48_000]), channel: .far)
        h.recorder.nearSourceChanged(gapFrames: -3)
        h.recorder.append(samples(2000, 32_000), channel: .near)
        let folder = try stop(h)
        #expect(try read(folder, "far_remote.wav") == far)
        let near = try read(folder, "near_me.wav")
        #expect(near.count == 16_000 + 5_000 + 32_000 - 3)
    }

    @Test func nearAndFarStayAlignedThroughASwitch() throws {
        // Both channels fed the same wall-clock span; the gap is the time
        // between the old device's last frame and the new device's first.
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 32_000), channel: .near)
        h.recorder.append(samples(5, 32_000 + 160 + 32_000), channel: .far)
        h.recorder.nearSourceChanged(gapFrames: 160)
        h.recorder.append(samples(2000, 32_000), channel: .near)
        let folder = try stop(h)
        let near = try read(folder, "near_me.wav")
        let far = try read(folder, "far_remote.wav")
        #expect(near.count == far.count)
        #expect(near[32_000..<32_160].allSatisfy { $0 == 0 })
        #expect(near[32_160] == 2000)
    }

    @Test func largeGapIsWrittenInChunks() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 100), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: NearSwitchGap.maxGapFrames)
        h.recorder.append(samples(2000, 100), channel: .near)
        #expect(h.recorder.status().frames == Int64(100 + NearSwitchGap.maxGapFrames + 100))
        let folder = try stop(h)
        let near = try read(folder, "near_me.wav")
        #expect(near.count == 100 + 80_000 + 100)
        #expect(near[100..<80_100].allSatisfy { $0 == 0 })
        #expect(near[80_100] == 2000)
    }

    @Test func gapWriteFailureStopsLikeAppend() throws {
        let h = try MacRecorderHarness(maxDataBytes: 2 * 2_000)
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 1_000), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: 5_000)
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .fileFailed)
        #expect(h.recorder.status().phase == .recording)
    }

    @Test func fullyDroppedBatchCountsAsAudioForTheWatchdog() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        try start(h)
        h.recorder.append(samples(1000, 1_600), channel: .far)
        h.recorder.append(samples(1000, 1_600), channel: .near)
        h.recorder.nearSourceChanged(gapFrames: -1_600)
        h.clock.advance(by: 4)
        h.recorder.append(samples(1000, 1_600), channel: .far)
        h.recorder.append(samples(2000, 1_000), channel: .near)  // all dropped
        h.clock.advance(by: 4)
        h.recorder.append(samples(1000, 1_600), channel: .far)
        h.recorder.checkInputs()
        #expect(h.stopRequests.isEmpty)
    }

    @Test func nearSourceChangedOutsideARecordingDoesNothing() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.recorder.nearSourceChanged(gapFrames: 160)
        #expect(h.recorder.status().frames == 0)
        #expect(h.stopRequests.isEmpty)
    }
}
