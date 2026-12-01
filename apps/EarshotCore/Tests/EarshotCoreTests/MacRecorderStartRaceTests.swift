import Foundation
import Testing
import EarshotCore

/// A delivery pass can run at any moment, even while Record is making its folder.
struct MacRecorderStartRaceTests {
    private final class Passes: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(step: MacRecorderStartStep, delivered: Int, hiddenSeen: Bool, visible: [String])] = []

        func add(_ step: MacRecorderStartStep, delivered: Int, hiddenSeen: Bool, visible: [String]) {
            lock.withLock { entries.append((step, delivered, hiddenSeen, visible)) }
        }

        var all: [(step: MacRecorderStartStep, delivered: Int, hiddenSeen: Bool, visible: [String])] {
            lock.withLock { entries }
        }
    }

    @Test func aDeliveryPassAtEachPointOfStartLeavesTheRecordingAlone() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let staging = h.staging
        let root = MeetingsRoot(url: h.meetingsRoot)
        let parent = staging.parent(for: .context(.business))
        let passes = Passes()
        h.onStartStep { step in
            let report = RecordingDelivery.deliverAll(from: staging, to: root)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []).sorted()
            passes.add(step, delivered: report.delivered.count,
                       hiddenSeen: names.contains { $0.hasPrefix(MacRecorder.newFolderPrefix) },
                       visible: names.filter { !$0.hasPrefix(".") })
        }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)

        let seen = passes.all
        #expect(seen.map(\.step) == [.hiddenFolderCreated, .markerWritten, .renamed])
        // Nothing was delivered at any point.
        #expect(seen.allSatisfy { $0.delivered == 0 })
        // Before the rename the folder is hidden and nothing unmarked is visible; the pass left it in place.
        #expect(seen[0].hiddenSeen && seen[0].visible.isEmpty)
        #expect(seen[1].hiddenSeen && seen[1].visible.isEmpty)
        // After the rename it is visible and marked.
        #expect(!seen[2].hiddenSeen && seen[2].visible == [folder.name])
        #expect(RecordingFinisher.isUnfinished(folder))
        #expect(h.recorder.status().frames == 16_000)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("far_remote.wav")) == 1.0)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("near_me.wav")) == 1.0)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: h.meetingsRoot.path)) ?? []).isEmpty)
        _ = h.recorder.stop()
    }

    @Test func aHiddenFolderFromAKilledStartIsRemovedAtRecovery() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let parent = h.staging.parent(for: .context(.business))
        let stale = parent.appendingPathComponent(".new-STALE", isDirectory: true)
        let withAudio = parent.appendingPathComponent(".new-AUDIO", isDirectory: true)
        for url in [stale, withAudio] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: url.appendingPathComponent(".earshot-recording"))
        }
        try Data("pcm".utf8).write(to: withAudio.appendingPathComponent("far_remote.wav"))
        _ = MacRecordingFinisher.recover(in: h.staging, encoder: h.encoder, timeZone: h.timeZone, now: h.clock.now())
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        // One with anything else in it is left for a person.
        #expect(FileManager.default.fileExists(atPath: withAudio.path))
    }
}
