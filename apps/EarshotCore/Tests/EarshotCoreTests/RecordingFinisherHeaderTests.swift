import Foundation
import Testing
import EarshotCore

struct RecordingFinisherHeaderTests {
    private let utc = TimeZone(identifier: "UTC")!

    /// A marked folder holding far_remote.wav of `bytes`, as a kill leaves it.
    private func marked(_ h: RecorderHarness, name: String = "2026-11-27_090000_cli",
                        wav bytes: Data) throws -> MeetingFolder {
        let url = h.root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = MeetingFolder(url: url)
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        try bytes.write(to: folder.fileURL("far_remote.wav"))
        return folder
    }

    private func exists(_ folder: MeetingFolder) -> Bool {
        FileManager.default.fileExists(atPath: folder.url.path)
    }

    @Test(arguments: [0, 43]) func headerlessWAVIsDiscarded(size: Int) throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try marked(h, wav: Data(repeating: 1, count: size))
        let outcome = try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc)
        #expect(outcome == .discarded)
        #expect(!exists(folder))
        #expect(h.encoder.calls.isEmpty)
    }

    @Test func recoverRemovesHeaderlessRecording() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let short = try marked(h, name: "2026-11-27_090000_a", wav: Data())
        let foreign = try marked(h, name: "2026-11-27_100000_b", wav: Data(repeating: 9, count: 100))
        let results = RecordingFinisher.recover(in: h.root, excluding: nil, encoder: h.encoder, timeZone: utc)
        #expect(results.map(\.folderName) == [short.name, foreign.name])
        #expect(results.map(\.outcome) == [.discarded, .keptWAV(.notARecording)])
        #expect(!exists(short))
        #expect(exists(foreign))
    }

    @Test func fullHeaderKeepsOldBehaviour() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let empty = try marked(h, name: "2026-11-27_090000_a", wav: WAVRecording.header(dataBytes: 0))
        #expect(try RecordingFinisher.finish(empty, encoder: h.encoder, timeZone: utc) == .discarded)
        #expect(!exists(empty))

        let foreign = try marked(h, name: "2026-11-27_100000_b", wav: Data(repeating: 9, count: 100))
        #expect(try RecordingFinisher.finish(foreign, encoder: h.encoder, timeZone: utc) == .keptWAV(.notARecording))
        #expect(exists(foreign))
        #expect(!RecordingFinisher.isUnfinished(foreign))
    }
}
