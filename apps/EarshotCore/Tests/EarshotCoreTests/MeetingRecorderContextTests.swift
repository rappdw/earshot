import Foundation
import Testing
import EarshotCore

struct MeetingRecorderContextTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func contextText(_ h: RecorderHarness, _ name: String) throws -> String? {
        try h.record(in: name).json["context"]?.stringValue
    }

    @Test func startWritesContext() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A", context: .personal)
        #expect(try contextText(h, folder.name) == "personal")
        #expect(try h.record(in: folder.name).json.keys.last == "context")
        h.recorder.append(sineSamples(seconds: 1))
        _ = h.recorder.stop()
        #expect(try contextText(h, folder.name) == "personal")
        #expect(try h.record(in: folder.name).json.keys.last == "context")
    }

    @Test func startWithoutContextWritesNoKey() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        #expect(try h.record(in: folder.name).json["context"] == nil)
        _ = h.recorder.stop()
    }

    @Test func finishAndRecoveryKeepContext() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let stopped = try h.recorder.start(title: "A", context: .personal)
        h.recorder.append(sineSamples(seconds: 1))
        _ = h.recorder.stop()
        _ = try RecordingFinisher.finish(stopped, encoder: h.encoder, timeZone: utc)
        #expect(try contextText(h, stopped.name) == "personal")

        h.clock.advance(by: 5)
        let abandoned = try h.recorder.start(title: "B", context: .business)
        h.recorder.append(sineSamples(seconds: 1))
        let results = RecordingFinisher.recover(in: h.root, excluding: stopped.name, encoder: h.encoder, timeZone: utc)
        #expect(results.contains { $0.folderName == abandoned.name })
        #expect(try contextText(h, abandoned.name) == "business")
    }

    @Test func renameKeepsContext() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A", context: .personal)
        h.recorder.append(sineSamples(seconds: 1))
        _ = h.recorder.stop()
        _ = try RecordingFinisher.finish(folder, encoder: h.encoder, timeZone: utc)
        _ = try MeetingRename.rename(folder, to: "Renamed")
        #expect(try h.record(in: folder.name).title == "Renamed")
        #expect(try contextText(h, folder.name) == "personal")
    }
}
