import Foundation
import Testing
import EarshotCore

struct MeetingAudioRemovalTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private let audioNames = ["far_remote.wav", "far_remote.flac", "near_me.wav", "near_me.flac",
                              "monitor_stereo.wav", "monitor_stereo.flac"]

    private func files(_ audio: [String] = ["far_remote.flac", "near_me.flac"],
                       drop: [String] = []) -> [String: Data] {
        var all = ShareWorld.fullFiles()
        all["far_remote.flac"] = nil
        all[".earmark-summary.json"] = Data("{}".utf8)
        for name in audio { all[name] = Data(count: 64) }
        for name in drop { all[name] = nil }
        return all
    }

    private func exists(_ folder: MeetingFolder, _ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.fileURL(name).path)
    }

    private func listing(_ folder: MeetingFolder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
    }

    @Test func removesEveryAudioFileAndKeepsTheRest() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: files(audioNames))
        let kept = ["meeting.json", "transcript.json", "transcript.md", "notes.md", ".earmark-summary.json"]
        var before: [String: Data] = [:]
        for name in kept { before[name] = try Data(contentsOf: folder.fileURL(name)) }
        let count = try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc)
        #expect(count == 6)
        #expect(listing(folder) == kept.sorted())
        for name in kept { #expect(try Data(contentsOf: folder.fileURL(name)) == before[name]) }
    }

    @Test func refusalOrder() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let missing = MeetingFolder(url: w.root.appendingPathComponent("nope"))
        #expect(MeetingAudioRemoval.refusal(for: missing) == .notFound)

        // Everything wrong at once: the first check wins, then each later one in turn.
        var bad = files(drop: ["far_remote.flac", "near_me.flac", "transcript.json"])
        bad[".earmark.json"] = Data("{}".utf8)
        bad[RecordingFinisher.markerFileName] = Data()
        let folder = try w.meeting("2026-11-28_090000_a", files: bad)
        #expect(MeetingAudioRemoval.refusal(for: folder) == .stillRecording)
        try FileManager.default.removeItem(at: folder.fileURL(RecordingFinisher.markerFileName))
        #expect(MeetingAudioRemoval.refusal(for: folder) == .noTranscript)
        try Data("{}".utf8).write(to: folder.fileURL("transcript.json"))
        #expect(MeetingAudioRemoval.refusal(for: folder) == .beingTranscribed)
        try FileManager.default.removeItem(at: folder.fileURL(".earmark.json"))
        #expect(MeetingAudioRemoval.refusal(for: folder) == .noAudio)
        try Data(count: 8).write(to: folder.fileURL("near_me.wav"))
        #expect(MeetingAudioRemoval.refusal(for: folder) == nil)
    }

    @Test func refusedWithEarmarkJob() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var all = files()
        all[".earmark.json"] = Data("{}".utf8)
        let folder = try w.meeting(files: all)
        #expect(throws: AudioRemovalError.beingTranscribed) {
            try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc)
        }
        #expect(exists(folder, "far_remote.flac"))
        #expect(exists(folder, "near_me.flac"))
    }

    @Test func refusedWithoutTranscript() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: files(drop: ["transcript.json"]))
        #expect(throws: AudioRemovalError.noTranscript) {
            try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc)
        }
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func refusedUnfinished() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var all = files()
        all[RecordingFinisher.markerFileName] = Data()
        let folder = try w.meeting(files: all)
        #expect(throws: AudioRemovalError.stillRecording) {
            try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc)
        }
        #expect(exists(folder, "far_remote.flac"))
    }

    @Test func noAudio() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: files([], drop: []))
        #expect(throws: AudioRemovalError.noAudio) {
            try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc)
        }
        let monitorOnly = try w.meeting("2026-11-28_090000_m", files: files(["monitor_stereo.wav"]))
        #expect(throws: AudioRemovalError.noAudio) {
            try MeetingAudioRemoval.removeAudio(monitorOnly, context: nil, timeZone: utc)
        }
        #expect(exists(monitorOnly, "monitor_stereo.wav"))
    }

    @Test func notFound() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let missing = MeetingFolder(url: w.root.appendingPathComponent("gone"))
        #expect(throws: AudioRemovalError.notFound) {
            try MeetingAudioRemoval.removeAudio(missing, context: nil, timeZone: utc)
        }
    }

    private final class Failing: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func record(_ url: URL) { lock.withLock { urls.append(url) } }
        var names: [String] { lock.withLock { urls.map(\.lastPathComponent) } }
    }

    @Test func oneFailureStillTriesTheRest() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: files(["far_remote.flac", "near_me.flac", "monitor_stereo.wav"]))
        let tried = Failing()
        struct Refused: Error {}
        #expect(throws: AudioRemovalError.couldNotRemove) {
            try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: utc) { url in
                tried.record(url)
                if url.lastPathComponent == "far_remote.flac" { throw Refused() }
                try FileManager.default.removeItem(at: url)
            }
        }
        #expect(tried.names == ["far_remote.flac", "near_me.flac", "monitor_stereo.wav"])
        #expect(exists(folder, "far_remote.flac"))
        #expect(!exists(folder, "near_me.flac"))
        #expect(!exists(folder, "monitor_stereo.wav"))
        #expect(exists(folder, "transcript.json"))
    }

    @Test func isOfferedRule() {
        for bits in 0..<16 {
            let transcript = bits & 1 != 0, audio = bits & 2 != 0, job = bits & 4 != 0, flight = bits & 8 != 0
            let expected = transcript && audio && !job && !flight
            #expect(MeetingAudioRemoval.isOffered(hasTranscript: transcript, hasAudio: audio,
                                                  hasTranscriptionJob: job, transcriptionInFlight: flight) == expected)
        }
    }

    @Test func messages() {
        let iPhone: [AudioRemovalError: String] = [
            .notFound: "This meeting is no longer on this iPhone.",
            .stillRecording: "This recording is still being saved. Try again when it is finished.",
            .beingDelivered: "SoundMargin is still moving this recording into the meetings folder. Try again in a moment.",
            .beingTranscribed: "This meeting is being transcribed. Try again when it is finished.",
            .beingShared: "This meeting is being shared. Try again when the share is finished.",
            .noTranscript: "The recording is kept until the meeting has a transcript.",
            .noAudio: "This meeting's audio was already removed.",
            .couldNotRemove: "SoundMargin could not remove all of the recording's audio. Some of it may be left.",
        ]
        var mac = iPhone
        mac[.notFound] = "This meeting is no longer in the meetings folder."
        mac[.stillRecording] = "This meeting is still being recorded. Try again when the recording has stopped."
        for error in AudioRemovalError.allCases {
            #expect(error.message(for: .iPhone) == iPhone[error])
            #expect(error.message(for: .mac) == mac[error])
        }
        #expect(MeetingAudioRemoval.confirmationTitle == "Delete this recording?")
        #expect(MeetingAudioRemoval.confirmButtonTitle == "Delete Recording")
        #expect(MeetingAudioRemoval.confirmationMessage(for: .iPhone) ==
                "The audio is removed from this iPhone. The transcript, the summary and the meeting's details are kept.")
        #expect(MeetingAudioRemoval.confirmationMessage(for: .mac) ==
                "The audio files are removed from the meeting folder. The transcript, the notes and meeting.json are kept. This cannot be undone.")
    }
}
