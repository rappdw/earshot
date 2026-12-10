import Foundation
import Testing
import EarshotCore

struct MeetingAudioTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func touch(_ name: String, in dir: URL) throws {
        try Data([0]).write(to: dir.appendingPathComponent(name))
    }

    @Test func findsFlac() throws {
        try withFolder { dir in
            try touch("far_remote.flac", in: dir)
            #expect(MeetingAudio.find(.far, in: dir)?.lastPathComponent == "far_remote.flac")
        }
    }

    @Test func findsWav() throws {
        try withFolder { dir in
            try touch("near_me.wav", in: dir)
            #expect(MeetingAudio.find(.near, in: dir)?.lastPathComponent == "near_me.wav")
        }
    }

    @Test func wavWinsWhenBothExist() throws {
        // find_audio tries .wav first: both exist only after an interrupted clean by the command-line tool,
        // and then the .flac may be incomplete.
        try withFolder { dir in
            try touch("far_remote.flac", in: dir)
            try touch("far_remote.wav", in: dir)
            #expect(MeetingAudio.find(.far, in: dir)?.lastPathComponent == "far_remote.wav")
            #expect(MeetingFolder(url: dir).audio(.far)?.lastPathComponent == "far_remote.wav")
            #expect(MeetingAudio.extensions == ["wav", "flac"])
        }
    }

    @Test func ignoresDirectoriesNamedLikeAudio() throws {
        try withFolder { dir in
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("far_remote.wav"), withIntermediateDirectories: false)
            #expect(MeetingAudio.find(.far, in: dir) == nil)
            try touch("far_remote.flac", in: dir)
            #expect(MeetingAudio.find(.far, in: dir)?.lastPathComponent == "far_remote.flac")
        }
    }

    @Test func followsSymlinks() throws {
        try withFolder { dir in
            let real = dir.appendingPathComponent("elsewhere.bin")
            try Data([0]).write(to: real)
            try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("near_me.wav"), withDestinationURL: real)
            #expect(MeetingAudio.find(.near, in: dir) != nil)
            try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("far_remote.wav"),
                                                       withDestinationURL: dir.appendingPathComponent("missing"))
            #expect(MeetingAudio.find(.far, in: dir) == nil)
        }
    }

    @Test func nothingGivesNil() throws {
        try withFolder { dir in
            #expect(MeetingAudio.find(.near, in: dir) == nil)
            #expect(MeetingAudio.find(.far, in: dir) == nil)
            try touch("monitor_stereo.wav", in: dir)
            #expect(MeetingAudio.find(.far, in: dir) == nil)
        }
    }

    @Test func nearAndFarUseTheirBaseNames() throws {
        try withFolder { dir in
            try touch("near_me.wav", in: dir)
            try touch("far_remote.flac", in: dir)
            #expect(MeetingChannel.near.audioBaseName == "near_me")
            #expect(MeetingChannel.far.audioBaseName == "far_remote")
            #expect(MeetingAudio.find(.near, in: dir)?.lastPathComponent == "near_me.wav")
            #expect(MeetingAudio.find(.far, in: dir)?.lastPathComponent == "far_remote.flac")
            #expect(MeetingChannel.allCases == [.near, .far])
        }
    }
}
