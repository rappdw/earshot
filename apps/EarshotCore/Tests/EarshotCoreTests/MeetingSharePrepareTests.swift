import Foundation
import Testing
import EarshotCore

struct MeetingSharePrepareTests {
    private let name = ShareWorld.name

    private func prepare(_ w: ShareWorld, _ folder: MeetingFolder, _ format: ShareFormat, audio: Bool = false,
                         limits: MeetingBundleLimits = .standard, log: ProtectLog = ProtectLog()) throws -> SharePackage {
        try MeetingShare.prepare(folder, format: format, includeAudio: audio, outgoing: w.outgoing,
                                 limits: limits, protect: { try log.record($0) })
    }

    private func refusal(_ body: () throws -> SharePackage) -> MeetingShareError? {
        do { _ = try body() } catch let e as MeetingShareError { return e } catch { return nil }
        return nil
    }

    @Test func bundleWithAudioHoldsMeetingFiles() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files[".earmark-summary.json"] = ShareWorld.text("{}")
        files[".earshot-ignore"] = Data()
        let folder = try w.meeting(files: files)
        let package = try prepare(w, folder, .bundle, audio: true)
        let ids = w.packages()
        #expect(ids.count == 1)
        #expect(package.directory.lastPathComponent == ids.first)
        let inside = try FileManager.default.contentsOfDirectory(atPath: package.directory.path)
        #expect(inside == [name + ".earshotmeeting"])
        #expect(package.files.map(\.lastPathComponent) == [name + ".earshotmeeting"])
        let bundleURL = try #require(package.files.first)
        let contents = try MeetingBundle.inspect(at: bundleURL)
        #expect(contents.entries.map(\.file.rawValue)
                == ["meeting.json", "transcript.json", "transcript.md", "notes.md", "far_remote.flac"])
    }

    @Test func bundleWithoutAudioLeavesAudioOut() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let package = try prepare(w, folder, .bundle, audio: false)
        let bundleURL = try #require(package.files.first)
        let contents = try MeetingBundle.inspect(at: bundleURL)
        #expect(contents.entries.map(\.file.rawValue) == ["meeting.json", "transcript.json", "transcript.md", "notes.md"])
    }

    @Test func audioRequestedButRemovedIsRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["far_remote.flac"] = nil
        let folder = try w.meeting(files: files)
        #expect(refusal { try prepare(w, folder, .bundle, audio: true) } == .audioRemoved)
        #expect(w.packages().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: w.outgoing.path))
    }

    @Test func bundleWithoutRecordIsRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["meeting.json"] = nil
        let folder = try w.meeting(files: files)
        #expect(refusal { try prepare(w, folder, .bundle) } == .noRecord)
        let badName = try w.meeting("Weekly Sync!", files: ShareWorld.fullFiles())
        #expect(refusal { try prepare(w, badName, .bundle) } == .noRecord)
        #expect(w.packages().isEmpty)
    }

    @Test func unfinishedAndMissingAreRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files[RecordingFinisher.markerFileName] = Data()
        let folder = try w.meeting(files: files)
        #expect(refusal { try prepare(w, folder, .text) } == .stillRecording)
        #expect(refusal { try prepare(w, folder, .bundle) } == .stillRecording)
        let gone = MeetingFolder(url: w.root.appendingPathComponent("2026-11-28_090000_gone"))
        #expect(refusal { try prepare(w, gone, .text) } == .notFound)
        #expect(w.packages().isEmpty)
    }

    @Test func textShareCopiesFilesUnchanged() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let package = try prepare(w, folder, .text)
        #expect(package.files.map(\.lastPathComponent) == [name + "-transcript.md", name + "-notes.md"])
        let transcript = try Data(contentsOf: package.files[0])
        let sourceTranscript = try Data(contentsOf: folder.fileURL("transcript.md"))
        #expect(transcript == sourceTranscript)
        #expect(String(decoding: transcript, as: UTF8.self).contains("\r\n[a](https://e.invalid)"))
        let notes = try Data(contentsOf: package.files[1])
        let sourceNotes = try Data(contentsOf: folder.fileURL("notes.md"))
        #expect(notes == sourceNotes)
        #expect(package.files.allSatisfy { $0.deletingLastPathComponent().path == package.directory.path })
    }

    @Test func textShareSkipsMissingNotes() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["notes.md"] = nil
        let folder = try w.meeting(files: files)
        let package = try prepare(w, folder, .text)
        #expect(package.files.map(\.lastPathComponent) == [name + "-transcript.md"])
    }

    @Test func textShareWithOnlyNotesWorks() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["transcript.md"] = nil
        let folder = try w.meeting(files: files)
        let package = try prepare(w, folder, .text)
        #expect(package.files.map(\.lastPathComponent) == [name + "-notes.md"])
    }

    @Test func textShareWithNothingIsRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ["meeting.json": ShareWorld.record()])
        #expect(refusal { try prepare(w, folder, .text) } == .nothingToShare)
        #expect(w.packages().isEmpty)
    }

    @Test func packageIsProtectedBeforeAndAfterWriting() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        try FileManager.default.createDirectory(at: w.outgoing, withIntermediateDirectories: true)
        try Data().write(to: w.outgoing.appendingPathComponent("stray"))
        let log = ProtectLog()
        let package = try prepare(w, folder, .bundle, log: log)
        #expect(log.calls == [
            ProtectLog.Call(path: w.outgoing.path, children: ["stray"]),
            ProtectLog.Call(path: package.directory.path, children: []),
            ProtectLog.Call(path: package.directory.path, children: [name + ".earshotmeeting"])])
    }

    @Test func protectFailureRemovesPackage() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let log = ProtectLog(failOn: 2)
        #expect(refusal { try prepare(w, folder, .bundle, log: log) } == .couldNotPrepare)
        #expect(w.packages().isEmpty)
        #expect(FileManager.default.fileExists(atPath: w.outgoing.path))
    }

    @Test func protectFailureAfterWritingRemovesPackage() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let log = ProtectLog(failOn: 3)
        #expect(refusal { try prepare(w, folder, .text, log: log) } == .couldNotPrepare)
        #expect(w.packages().isEmpty)
    }

    @Test func outgoingProtectFailureIsRefused() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let log = ProtectLog(failOn: 1)
        #expect(refusal { try prepare(w, folder, .text, log: log) } == .couldNotPrepare)
        #expect(w.packages().isEmpty)
    }

    @Test func exportFailureRemovesPackage() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let limits = MeetingBundleLimits(audioBytes: 1)
        #expect(refusal { try prepare(w, folder, .bundle, audio: true, limits: limits) } == .tooLarge)
        #expect(w.packages().isEmpty)
    }

    @Test func unreadableRecordIsNoRecord() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var files = ShareWorld.fullFiles()
        files["meeting.json"] = ShareWorld.text("not json")
        let folder = try w.meeting(files: files)
        #expect(refusal { try prepare(w, folder, .bundle) } == .noRecord)
        #expect(w.packages().isEmpty)
    }

    @Test func removeDeletesOnlyThePackage() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        let folder = try w.meeting(files: ShareWorld.fullFiles())
        let first = try prepare(w, folder, .text)
        let second = try prepare(w, folder, .text)
        MeetingShare.remove(first)
        #expect(!FileManager.default.fileExists(atPath: first.directory.path))
        #expect(FileManager.default.fileExists(atPath: second.directory.path))
        #expect(FileManager.default.fileExists(atPath: w.outgoing.path))
        MeetingShare.remove(first)
    }

    @Test func sweepRemovesLeftovers() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        MeetingShare.sweep(outgoing: w.outgoing)
        let fm = FileManager.default
        for id in ["a", "b"] {
            try fm.createDirectory(at: w.outgoing.appendingPathComponent(id), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: w.outgoing.appendingPathComponent(id).appendingPathComponent("f.md"))
        }
        try Data("x".utf8).write(to: w.outgoing.appendingPathComponent("stray"))
        MeetingShare.sweep(outgoing: w.outgoing)
        #expect(w.packages().isEmpty)
        #expect(fm.fileExists(atPath: w.outgoing.path))
    }

    @Test func messagesAreExact() {
        let expected: [MeetingShareError: String] = [
            .stillRecording: "This recording is still being saved. Try again when it is finished.",
            .notFound: "This meeting is no longer on this iPhone.",
            .noRecord: "This meeting's details could not be read, so it cannot be sent to a Mac.",
            .audioRemoved: "The audio of this meeting has been removed. Turn off Include audio to send the rest.",
            .nothingToShare: "There is no transcript or summary to share yet.",
            .tooLarge: "This meeting is too large to send. Turn off Include audio and try again.",
            .couldNotPrepare: "SoundMargin could not prepare the file. Free some space and try again."]
        #expect(expected.count == MeetingShareError.allCases.count)
        for error in MeetingShareError.allCases { #expect(error.message == expected[error]) }
        #expect(MeetingShareText.bundleTitle == "Send to SoundMargin on a Mac")
        #expect(MeetingShareText.bundleDetail
                == "One file that SoundMargin on a Mac imports, with the transcript and the summary.")
        #expect(MeetingShareText.includeAudio == "Include audio")
        #expect(MeetingShareText.textTitle == "Share as text")
        #expect(MeetingShareText.textDetail == "The transcript and the summary as Markdown files.")
        #expect(MeetingShareText.noText == "There is no transcript or summary to share yet.")
        #expect(MeetingShareText.destinationNotice
                == "Choose AirDrop or Save to Files. Other apps can send it off this iPhone.")
        #expect(MeetingShareText.preparing == "Preparing the file")
        #expect(MeetingShare.transcriptSuffix == "-transcript.md")
        #expect(MeetingShare.notesSuffix == "-notes.md")
    }
}
