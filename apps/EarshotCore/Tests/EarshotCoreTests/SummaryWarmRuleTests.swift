import Foundation
import Testing
import EarshotCore

struct SummaryWarmRuleTests {
    private let t = FakeClock.defaultStart

    // MARK: The limit

    @Test func isDue() {
        #expect(SummaryWarmRule.isDue(now: t, last: nil))
        #expect(!SummaryWarmRule.isDue(now: t, last: t))
        #expect(!SummaryWarmRule.isDue(now: t.addingTimeInterval(119.999), last: t))
        #expect(SummaryWarmRule.isDue(now: t.addingTimeInterval(120), last: t))
        #expect(SummaryWarmRule.isDue(now: t.addingTimeInterval(-1), last: t))
        #expect(SummaryWarmRule.minimumInterval == 120)
    }

    // MARK: The version

    @Test(arguments: [("1.4", true), ("1.4.0", true), ("1.10", true), ("2.0", true), ("1.3", false), ("1.2.9", false)])
    func versionResultByNumber(text: String, sends: Bool) {
        let result = SummaryWarmRule.versionResult(EarmarkIdentity(label: nil, apiVersionText: text))
        #expect(result == (sends ? nil : .serverTooOld))
    }

    @Test(arguments: [nil, "v1.4", "1.4-beta", "", "one"] as [String?])
    func versionResultUnknown(text: String?) {
        #expect(SummaryWarmRule.versionResult(EarmarkIdentity(label: nil, apiVersionText: text)) == .versionUnknown)
    }

    // MARK: Errors of the warm call

    @Test func resultForWarmError() {
        func error(_ status: Int?) -> EarmarkError {
            status.map { EarmarkError(status: $0, detail: "") } ?? EarmarkError(noResponse: URLError(.timedOut))
        }
        #expect(SummaryWarmRule.result(forWarmError: error(401)) == .tokenRejected)
        #expect(SummaryWarmRule.result(forWarmError: error(503)) == .unavailable)
        #expect(SummaryWarmRule.result(forWarmError: error(nil)) == .noResponse)
        #expect(SummaryWarmRule.result(forWarmError: error(404)) == .otherStatus)
        #expect(SummaryWarmRule.result(forWarmError: error(500)) == .otherStatus)
        #expect(SummaryWarmRule.result(forWarmError: CancellationError()) == .noResponse)
        #expect(SummaryWarmRule.result(forWarmError: URLError(.timedOut)) == .noResponse)
    }

    // MARK: Opened

    private func folder(_ build: (MeetingFolder) throws -> Void) throws -> MeetingFolder {
        let dir = try RepoFiles.temporaryDirectory()
        let folder = try MeetingFolder.create(in: dir, startedAt: t, title: "Weekly sync",
                                              timeZone: TimeZone(identifier: "UTC")!)
        try build(folder)
        return folder
    }

    private func write(_ folder: MeetingFolder, _ name: String) throws {
        try Data("x".utf8).write(to: folder.fileURL(name))
    }

    @Test func wantsWarmWithTranscriptAndNoNotes() throws {
        let f = try folder { try write($0, "transcript.json") }
        #expect(SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithNotes() throws {
        let f = try folder { try write($0, "transcript.json"); try write($0, "notes.md") }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithUnreadableNotes() throws {
        let f = try folder { try write($0, "transcript.json"); try write($0, "notes.md") }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: f.fileURL("notes.md").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.fileURL("notes.md").path) }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithNotesDirectory() throws {
        let f = try folder {
            try write($0, "transcript.json")
            try FileManager.default.createDirectory(at: $0.fileURL("notes.md"), withIntermediateDirectories: false)
        }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithDanglingNotesSymlink() throws {
        let f = try folder {
            try write($0, "transcript.json")
            try FileManager.default.createSymbolicLink(atPath: $0.fileURL("notes.md").path,
                                                       withDestinationPath: "/nonexistent.invalid/none")
        }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithoutTranscript() throws {
        let f = try folder { try write($0, "meeting.json") }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithTranscriptMarkdownOnly() throws {
        let f = try folder { try write($0, "transcript.md") }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }

    @Test func notWithTranscriptDirectory() throws {
        let f = try folder {
            try FileManager.default.createDirectory(at: $0.fileURL("transcript.json"), withIntermediateDirectories: false)
        }
        #expect(!SummaryWarmRule.wantsWarm(f))
    }
}
