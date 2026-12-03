import Foundation
import Testing
import EarshotCore

struct PhoneAudioRetentionRemoveTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func make() throws -> (ShareWorld, PhoneAudioRetention, MemoryLogSink, MeetingFolder) {
        let world = try ShareWorld()
        let sink = MemoryLogSink()
        let retention = PhoneAudioRetention(root: world.root, clock: FakeClock(), timeZone: utc,
                                            logger: AppLogger(category: "test", sink: sink))
        var files = ShareWorld.fullFiles()
        files["near_me.flac"] = Data(count: 10)
        let folder = try world.meeting(files: files)
        return (world, retention, sink, folder)
    }

    private func exists(_ folder: MeetingFolder, _ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.fileURL(name).path)
    }

    @Test func removesAndCounts() async throws {
        let (world, retention, sink, folder) = try make()
        defer { world.remove() }
        let count = try await retention.removeAudio(folderName: folder.name, transcriptionInFlight: false)
        #expect(count == 2)
        #expect(!exists(folder, "far_remote.flac"))
        #expect(!exists(folder, "near_me.flac"))
        #expect(exists(folder, "transcript.json"))
        #expect(exists(folder, "meeting.json"))
        #expect(sink.entries.map(\.message).contains("audio removed by the user, 2 files"))
    }

    @Test func refusedWhileHeld() async throws {
        let (world, retention, _, folder) = try make()
        defer { world.remove() }
        let name = folder.name
        await retention.whileHolding(name) {
            await #expect(throws: AudioRemovalError.beingShared) {
                try await retention.removeAudio(folderName: name, transcriptionInFlight: false)
            }
        }
        #expect(exists(folder, "far_remote.flac"))
        let count = try await retention.removeAudio(folderName: name, transcriptionInFlight: false)
        #expect(count == 2)
    }

    @Test func refusedWhileInFlight() async throws {
        let (world, retention, _, folder) = try make()
        defer { world.remove() }
        await #expect(throws: AudioRemovalError.beingTranscribed) {
            try await retention.removeAudio(folderName: folder.name, transcriptionInFlight: true)
        }
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func notFound() async throws {
        let (world, retention, _, _) = try make()
        defer { world.remove() }
        for name in ["missing", "", ".hidden", "a/b"] {
            await #expect(throws: AudioRemovalError.notFound) {
                try await retention.removeAudio(folderName: name, transcriptionInFlight: false)
            }
        }
    }
}
