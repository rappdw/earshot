import Foundation
import Testing
import EarshotCore

struct MeetingPlaybackFilesTests {
    private func withFolder(_ names: [String], directories: [String] = [],
                            _ body: (URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in names { try Data(count: 4).write(to: dir.appendingPathComponent(name)) }
        for name in directories {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        try body(dir)
    }

    @Test func farThenNear() throws {
        try withFolder(["near_me.flac", "far_remote.flac"]) { dir in
            #expect(MeetingPlaybackFiles.files(in: dir).map(\.lastPathComponent) == ["far_remote.flac", "near_me.flac"])
        }
    }

    @Test func wavBeforeFlac() throws {
        try withFolder(["far_remote.flac", "far_remote.wav", "near_me.flac"]) { dir in
            #expect(MeetingPlaybackFiles.files(in: dir).map(\.lastPathComponent) == ["far_remote.wav", "near_me.flac"])
        }
    }

    @Test func monitorExcluded() throws {
        try withFolder(["monitor_stereo.wav", "far_remote.flac"]) { dir in
            #expect(MeetingPlaybackFiles.files(in: dir).map(\.lastPathComponent) == ["far_remote.flac"])
        }
    }

    @Test func directoryNamesIgnored() throws {
        try withFolder(["near_me.wav"], directories: ["far_remote.wav"]) { dir in
            #expect(MeetingPlaybackFiles.files(in: dir).map(\.lastPathComponent) == ["near_me.wav"])
        }
    }

    @Test func noneGivesEmpty() throws {
        try withFolder(["monitor_stereo.flac"]) { dir in
            #expect(MeetingPlaybackFiles.files(in: dir).isEmpty)
        }
    }
}
