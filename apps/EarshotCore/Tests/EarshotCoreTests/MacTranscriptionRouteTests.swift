import Foundation
import Testing
import EarshotCore

struct MacTranscriptionRouteTests {
    private func record(_ folder: MeetingFolder) throws -> MeetingRecord {
        let found = try folder.readRecord()
        return try #require(found)
    }

    private func choose(_ folder: MeetingFolder, userName: String? = nil) throws -> MacTranscriptionRoute {
        MacTranscriptionRoute.choose(folder: folder, record: try record(folder), userName: userName)
    }

    @Test func callWithBothChannels() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let near = try #require(folder.audio(.near))
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder) == .call(near: near, far: far))
    }

    @Test func inPersonIsRoomFar() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder, userName: "Alex") == .single(channel: .far, audio: far, speaker: "ROOM"))
    }

    @Test func inPersonWithNearAudioStillSendsFarAlone() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try Data(repeating: 1, count: 4096).write(to: folder.fileURL("near_me.flac"))
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder) == .single(channel: .far, audio: far, speaker: "ROOM"))
    }

    @Test func inPersonWithoutUsableFarIsNone() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting(farBytes: 100)
        try Data(repeating: 1, count: 4096).write(to: folder.fileURL("near_me.flac"))
        #expect(try choose(folder) == .none)
    }

    @Test func callMissingNearIsRemoteFar() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try FileManager.default.removeItem(at: folder.fileURL("near_me.flac"))
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder) == .single(channel: .far, audio: far, speaker: "REMOTE"))
    }

    @Test func callMissingFarIsNearWithUserName() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try FileManager.default.removeItem(at: folder.fileURL("far_remote.flac"))
        let near = try #require(folder.audio(.near))
        #expect(try choose(folder, userName: "Alex") == .single(channel: .near, audio: near, speaker: "Alex"))
        #expect(try choose(folder, userName: "  ") == .single(channel: .near, audio: near, speaker: "YOU"))
        #expect(try choose(folder) == .single(channel: .near, audio: near, speaker: "YOU"))
    }

    @Test func channelUnder1024BytesCountsAsMissing() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 1023)
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder) == .single(channel: .far, audio: far, speaker: "REMOTE"))
        let exact = try h.callMeeting(nearBytes: 1024)
        #expect(try choose(exact).slotName == "call")
    }

    @Test func shortNearWAVSendsFarAlone() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 43, farBytes: 4096, format: "wav")
        try FileManager.default.removeItem(at: folder.fileURL("far_remote.wav"))
        try Data(repeating: 1, count: 4096).write(to: folder.fileURL("far_remote.flac"))
        let far = try #require(folder.audio(.far))
        #expect(try choose(folder) == .single(channel: .far, audio: far, speaker: "REMOTE"))
    }

    @Test func nothingUsableIsNone() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let small = try h.callMeeting(nearBytes: 10, farBytes: 1023)
        #expect(try choose(small) == .none)
        let empty = try h.callMeeting()
        try FileManager.default.removeItem(at: empty.fileURL("near_me.flac"))
        try FileManager.default.removeItem(at: empty.fileURL("far_remote.flac"))
        #expect(try choose(empty) == .none)
    }

    @Test func slotNames() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let call = try h.callMeeting()
        #expect(try choose(call).slotName == "call")
        let room = try h.inPersonMeeting()
        #expect(try choose(room).slotName == "far")
        let nearOnly = try h.callMeeting()
        try FileManager.default.removeItem(at: nearOnly.fileURL("far_remote.flac"))
        #expect(try choose(nearOnly).slotName == "near")
        #expect(MacTranscriptionRoute.none.slotName == nil)
    }

    @Test func audioBytesIsTheSum() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let call = try h.callMeeting(nearBytes: 2000, farBytes: 3000)
        #expect(try choose(call).audioBytes == 5000)
        let room = try h.inPersonMeeting(farBytes: 1500)
        #expect(try choose(room).audioBytes == 1500)
        #expect(MacTranscriptionRoute.none.audioBytes == nil)
    }

    @Test func locationPaths() {
        let support = URL(fileURLWithPath: "/tmp/support", isDirectory: true)
        #expect(MacTranscriptionLocation.folder(applicationSupport: support).path == "/tmp/support/Transcription")
        #expect(MacTranscriptionLocation.uploadStaging(applicationSupport: support).path
                == "/tmp/support/Transcription/Uploads")
        #expect(MacTranscriptionLocation.deletionQueue(applicationSupport: support).path
                == "/tmp/support/Transcription/earmark-deletions.json")
    }
}
