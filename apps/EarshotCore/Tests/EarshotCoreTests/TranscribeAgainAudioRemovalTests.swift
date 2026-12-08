import Foundation
import Testing
import EarshotCore

struct TranscribeAgainAudioRemovalTests {
    @Test func refusedWhileRequested() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        #expect(MeetingAudioRemoval.refusal(for: folder) == nil)
        try h.requestTranscribeAgain(folder)
        #expect(MeetingAudioRemoval.refusal(for: folder) == .beingTranscribed)
        #expect(throws: AudioRemovalError.beingTranscribed) {
            try MeetingAudioRemoval.removeAudio(folder, context: .business, timeZone: MacTranscriberHarness.utc)
        }
        #expect(h.exists(folder, "near_me.flac") && h.exists(folder, "far_remote.flac"))
        try folder.clearTranscribeAgain()
        #expect(MeetingAudioRemoval.refusal(for: folder) == nil)
    }

    @Test func earlierChecksStillComeFirst() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try folder.markTranscribeAgain()
        #expect(MeetingAudioRemoval.refusal(for: folder) == .noTranscript)
    }

    @Test func aDirectoryOfThatNameDoesNotRefuse() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try FileManager.default.createDirectory(at: folder.fileURL(".earshot-transcribe-again"),
                                                withIntermediateDirectories: true)
        #expect(MeetingAudioRemoval.refusal(for: folder) == nil)
    }
}
