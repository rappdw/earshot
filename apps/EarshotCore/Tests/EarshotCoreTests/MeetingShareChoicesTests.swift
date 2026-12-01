import Foundation
import Testing
import EarshotCore

struct MeetingShareChoicesTests {
    @Test func transcribedMeetingWithAudioOffersBoth() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        #expect(MeetingShare.choices(for: folder) == MeetingShareChoices(
            refusal: nil, canSendBundle: true, hasAudio: true, audioRemoved: false, canShareText: true))
    }

    @Test func untranscribedMeetingOffersBundleOnly() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ["meeting.json": ShareWorld.record(), "far_remote.flac": Data(count: 10)])
        let choices = MeetingShare.choices(for: folder)
        #expect(choices.canSendBundle)
        #expect(choices.hasAudio)
        #expect(!choices.canShareText)
        #expect(!choices.audioRemoved)
    }

    @Test func meetingWithoutRecordCannotBeBundled() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["meeting.json"] = nil
        let noRecord = try w.meeting(files: files)
        #expect(!MeetingShare.choices(for: noRecord).canSendBundle)
        #expect(MeetingShare.choices(for: noRecord).canShareText)
        let badName = try w.meeting("Weekly Sync!", files: ShareWorld.fullFiles())
        #expect(!MeetingShare.choices(for: badName).canSendBundle)
    }

    @Test func unfinishedRecordingIsRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files[RecordingFinisher.markerFileName] = Data()
        let folder = try w.meeting(files: files)
        #expect(MeetingShare.choices(for: folder) == MeetingShareChoices(
            refusal: .stillRecording, canSendBundle: false, hasAudio: false, audioRemoved: false, canShareText: false))
    }

    @Test func missingFolderIsNotFound() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = MeetingFolder(url: w.root.appendingPathComponent("2026-11-28_090000_gone"))
        #expect(MeetingShare.choices(for: folder) == MeetingShareChoices(
            refusal: .notFound, canSendBundle: false, hasAudio: false, audioRemoved: false, canShareText: false))
    }

    @Test func audioRemovedMeetingOffersNoAudio() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["far_remote.flac"] = nil
        let folder = try w.meeting(files: files)
        #expect(MeetingShare.choices(for: folder) == MeetingShareChoices(
            refusal: nil, canSendBundle: true, hasAudio: false, audioRemoved: true, canShareText: true))
    }

    @Test func nearAudioAloneCountsAsAudio() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["far_remote.flac"] = nil
        files["near_me.wav"] = Data(count: 10)
        let folder = try w.meeting(files: files)
        let choices = MeetingShare.choices(for: folder)
        #expect(choices.hasAudio)
        #expect(!choices.audioRemoved)
    }

    @Test func meetingWithNeitherTranscriptNorAudioIsNotAudioRemoved() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ["meeting.json": ShareWorld.record()])
        let choices = MeetingShare.choices(for: folder)
        #expect(!choices.audioRemoved)
        #expect(!choices.hasAudio)
        #expect(choices.canSendBundle)
    }

    @Test func notesAloneOfferText() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ["meeting.json": ShareWorld.record(), "notes.md": ShareWorld.text("x")])
        #expect(MeetingShare.choices(for: folder).canShareText)
    }
}
