import Foundation
import Testing
import EarshotCore

/// Builders for the Mac library tests: meetings the CLI made, staged
/// recordings, and a summary log.
enum MacLibraryFixtures {
    static let utc = TimeZone(identifier: "UTC")!

    /// An old whisperx-style transcript.json: numbered remote speakers, words,
    /// a diarization list, no channels.
    static let oldTranscriptJSON = Data("""
    {"language": "en",
     "segments": [
       {"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1",
        "words": [{"word": "hello", "start": 1.0, "end": 1.5, "score": 0.9, "speaker": "REMOTE-1"}]},
       {"start": 4.0, "end": 6.0, "text": "hi, thanks", "speaker": "YOU", "words": []},
       {"start": 7.0, "end": 9.0, "text": "right then", "speaker": "REMOTE-2", "words": []}],
     "diarization": [{"start": 1.0, "end": 3.0, "speaker": "REMOTE-1"}]}
    """.utf8)

    static let oldTranscriptText =
        "[00:00:01] REMOTE-1: hello there\n\n[00:00:04] YOU: hi, thanks\n\n[00:00:07] REMOTE-2: right then"

    /// A CLI call meeting: `.wav` audio of 90 seconds (no duration in meeting.json),
    /// an old transcript and notes.
    @discardableResult
    static func cliCallMeeting(in parent: URL, name: String = "2026-11-20_140000_vendor-call",
                               title: String? = "Vendor call", transcribed: Bool = true,
                               notes: String? = "## Summary\n- Budget agreed\n") throws -> URL {
        var files: [String: Data] = [
            "far_remote.wav": LibraryFixtures.wav(byteRate: 1000, dataBytes: 90_000),
            "near_me.wav": LibraryFixtures.wav(byteRate: 1000, dataBytes: 90_000),
        ]
        if transcribed {
            files["transcript.json"] = oldTranscriptJSON
            files["transcript.md"] = Data("# Transcript - Vendor call\n\nold markdown\n".utf8)
        }
        if let notes { files["notes.md"] = Data(notes.utf8) }
        return try LibraryFixtures.meeting(
            name, in: parent,
            record: LibraryFixtures.record(title: title, startedAt: "2026-11-20T14:00:00Z",
                                           endedAt: "2026-11-20T15:30:00Z", durationSec: nil),
            files: files)
    }

    /// A meeting with only transcript.md.
    @discardableResult
    static func markdownOnlyMeeting(in parent: URL, name: String = "2026-11-21_100000_old",
                                    markdown: String = "# Transcript - Old\n\n**[00:00:01] A:** words\n") throws -> URL {
        try LibraryFixtures.meeting(
            name, in: parent,
            record: LibraryFixtures.record(title: "Old", startedAt: "2026-11-21T10:00:00Z",
                                           endedAt: "2026-11-21T10:10:00Z", durationSec: 600),
            files: ["transcript.md": Data(markdown.utf8)])
    }

    /// A finished staged recording under the destination, with an optional delivery marker.
    @discardableResult
    static func stagedRecording(staging: MacRecordingStaging, destination: RecordingDestination,
                                name: String, marker: String? = nil) throws -> URL {
        let parent = staging.parent(for: destination)
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent("far_remote.flac"))
        if let marker {
            try Data(marker.utf8).write(to: url.appendingPathComponent(RecordingDelivery.deliveringMarkerName))
        }
        return url
    }
}

/// Every summary status and notes event a Mac summarizer reports, by key.
final class MacSummaryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var statusLog: [(key: String, status: SummaryStatus)] = []
    private var notesLog: [String] = []

    func record(_ key: String, _ status: SummaryStatus) { lock.withLock { statusLog.append((key, status)) } }
    func recordNotes(_ key: String) { lock.withLock { notesLog.append(key) } }

    var statuses: [(key: String, status: SummaryStatus)] { lock.withLock { statusLog } }
    var notes: [String] { lock.withLock { notesLog } }
    func statuses(of key: String) -> [SummaryStatus] { statuses.filter { $0.key == key }.map(\.status) }

    /// Yields until the key's log holds `status` (bounded).
    func waitForStatus(_ status: SummaryStatus, of key: String) async -> Bool {
        for _ in 0..<1_000_000 {
            if statuses(of: key).contains(status) { return true }
            await Task.yield()
        }
        return false
    }
}

extension MacTranscriberHarness {
    /// A summarizer over this harness's meetings folder, by Mac key.
    func macSummarizer(log: MacSummaryLog, onlyAppJobs: Bool = true,
                       root override: (@Sendable () async -> URL?)? = nil) -> PhoneSummarizer {
        let root = self.root
        let located: @Sendable () async -> URL? = override ?? { root }
        return PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(root: located), passResumesOnlyAppJobs: onlyAppJobs, clock: clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: sink),
            makeClient: { [self] in
                configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) : nil
            },
            statusChanged: { key, status in log.record(key, status) },
            notesWritten: { key in log.recordNotes(key) }))
    }

    /// The folder's summary request key now.
    func summaryKey(_ folder: MeetingFolder) throws -> String {
        let input = try #require(try folder.summaryInput())
        return try SummaryJob(transcript: input).requestKey()
    }

    /// Saves a summary state for the folder; `startedAt` nil is how the CLI writes it.
    func saveSummary(_ folder: MeetingFolder, _ phase: JobPhase, startedAt: Date?, key: String? = nil,
                     jobID: JobID? = TestEnv.jobID) throws {
        let id = phase == .submitting || phase == .failed ? nil : jobID
        let used = try key ?? summaryKey(folder)
        try MeetingJobStateFile(folder: folder.url, slot: .summary)
            .save(JobState(key: used, phase: phase, jobID: id, startedAt: startedAt))
    }

    /// A finished meeting with a transcript.md and transcript.json, in `context`.
    @discardableResult
    func transcribedMeeting(context: String? = "business", title: String? = "Weekly sync",
                            markdown: String = "# Transcript - Weekly sync\n\n**[00:00:01] ROOM:** we agreed the budget\n\n") throws -> MeetingFolder {
        let folder = try callMeeting(context: context, title: title)
        try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.fileURL("transcript.json"))
        try Data(markdown.utf8).write(to: folder.fileURL("transcript.md"))
        return folder
    }
}

extension MacTranscriberHarness {
    /// An editor over this harness's meetings folder and staging.
    func macEditor(transcriber: MacTranscriber, summarizer: PhoneSummarizer) -> MacMeetingEditor {
        MacMeetingEditor(root: root, staging: MacRecordingStaging(applicationSupport: support),
                         timeZone: MacTranscriberHarness.utc, clock: clock, transcriber: transcriber,
                         summarizer: summarizer, deletions: deletions)
    }

    var macStaging: MacRecordingStaging { MacRecordingStaging(applicationSupport: support) }

    /// A meeting the CLI is still recording: no end in meeting.json, audio written `age` seconds ago.
    @discardableResult
    func recordingCLIMeeting(name: String = "2026-11-28_090000_live", context: String? = nil,
                             age: TimeInterval = 10) throws -> MeetingFolder {
        let parent = context.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
        let url = try LibraryFixtures.meeting(
            name, in: parent,
            record: LibraryFixtures.record(title: "Live", startedAt: "2026-11-28T09:00:00Z", endedAt: nil, durationSec: nil),
            files: ["far_remote.wav": LibraryFixtures.wav(byteRate: 1000, dataBytes: 5_000)],
            modifiedAt: ["far_remote.wav": clock.now().addingTimeInterval(-age)])
        return MeetingFolder(url: url)
    }
}
