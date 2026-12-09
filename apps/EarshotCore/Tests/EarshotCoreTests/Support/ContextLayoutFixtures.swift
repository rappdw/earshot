import Foundation
import Testing
import EarshotCore

/// The fixed ids the context folder tests use, as the app's debug seams do.
enum ContextLayoutIDs {
    static let business = "0123456789ab"
    static let personal = "ba9876543210"
    static let other = "00ff00ff00ff"
}

/// A meetings folder with folders chosen for the contexts beside it, and
/// layouts over them. Everything is under the harness's temporary directory.
extension MacTranscriberHarness {
    /// A new, empty folder beside the meetings folder.
    @discardableResult
    func chosenFolder(_ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func chosen(_ id: String, _ url: URL?, path: String = "~/Chosen") -> ChosenFolder {
        ChosenFolder(id: id, url: url, displayPath: path)
    }

    /// Business and Personal as given. A nil current is the standard folder.
    func layout(business: ChosenFolder? = nil, businessEarlier: [ChosenFolder] = [],
                personal: ChosenFolder? = nil, personalEarlier: [ChosenFolder] = []) -> MeetingsLayout {
        MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: business.map { .chosen($0) } ?? .standard,
                           earlier: businessEarlier),
            ContextFolders(context: .personal, current: personal.map { .chosen($0) } ?? .standard,
                           earlier: personalEarlier),
        ])
    }

    /// The key of a meeting named `name` in the location.
    func key(_ name: String, in locationKey: String?) -> String {
        MacMeetingsLocation.key(folderName: name, locationKey: locationKey)
    }

    /// A finished call with both channels, named `name`, in `parent`.
    @discardableResult
    func namedCall(_ name: String, in parent: URL, title: String? = "Weekly sync",
                   transcribed: Bool = false) throws -> MeetingFolder {
        let started = FakeClock.defaultStart.addingTimeInterval(3600)
        let record = MeetingRecord.newRecording(
            title: title, mode: .call, profile: MacRecorder.profile, farDevice: "System audio",
            nearDevice: "Microphone", sampleRate: 16_000, farChannels: 1, nearChannels: 1, startedAt: started,
            endedAt: started.addingTimeInterval(60), durationSeconds: 60, stopReason: "manual",
            files: MeetingRecord.Files(farRemote: "far_remote.flac", nearMe: "near_me.flac"),
            timeZone: Self.utc)
        let url = try LibraryFixtures.meeting(
            name, in: parent, record: record.encoded(),
            files: ["far_remote.flac": Data(repeating: 0x66, count: 4096),
                    "near_me.flac": Data(repeating: 0x6E, count: 4096)])
        let folder = MeetingFolder(url: url)
        if transcribed {
            try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.fileURL("transcript.json"))
            try Data("# Transcript\n\n**[00:00:01] ROOM:** budget agreed\n\n".utf8)
                .write(to: folder.fileURL("transcript.md"))
        }
        return folder
    }

    /// A summarizer that finds meetings through `layout`.
    func macSummarizer(log: MacSummaryLog, layout: MeetingsLayout) -> PhoneSummarizer {
        PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(layout: { layout }), passResumesOnlyAppJobs: true, clock: clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: sink),
            makeClient: { [self] in
                configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) : nil
            },
            statusChanged: { key, status in log.record(key, status) },
            notesWritten: { key in log.recordNotes(key) }))
    }
}
