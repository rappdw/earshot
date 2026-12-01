import Foundation
import Testing
import EarshotCore

struct MeetingDeletionTests {
    private let far = TestEnv.jobID
    private let near = JobScript.otherID
    private let call = JobID("c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0")!
    private let extra = JobID("e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1")!
    private let summary = JobID("5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a")!

    private func entry(_ id: String, phase: String = "waiting") -> [String: Any] {
        ["key": "k", "phase": phase, "job_id": id]
    }

    private func write(_ object: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    /// A meeting folder in `root` with state files for the ids in the 4.5 test.
    private func meeting(in root: URL, name: String = "2026-11-28_0900_weekly") throws -> MeetingFolder {
        let url = try LibraryFixtures.meeting(
            name, in: root, record: LibraryFixtures.record(title: "Weekly", startedAt: "2026-11-28T09:00:00Z",
                                                           endedAt: "2026-11-28T09:30:00Z", durationSec: 1800),
            files: ["transcript.json": Data(#"{"segments": []}"#.utf8), "far_remote.flac": Data(repeating: 1, count: 64)])
        return MeetingFolder(url: url)
    }

    private func queue(_ dir: URL, root: URL) -> (EarmarkDeletionQueue, URL) {
        let file = PhoneMeetingsLocation.deletionQueue(root: root)
        return (EarmarkDeletionQueue(fileURL: file, clock: FakeClock(),
                                     logger: AppLogger(category: "test", sink: MemoryLogSink())), file)
    }

    @Test func jobIDsFromBothStateFiles() throws {
        try LibraryFixtures.withDirectory { dir in
            let folder = try meeting(in: dir)
            try write(["jobs": [
                "zeta": entry(extra.rawValue),
                "call": entry(call.rawValue),
                "near": entry(near.rawValue),
                "far": entry(far.rawValue),
                "alpha": entry("not a valid id!"),
                "beta": entry(far.rawValue),       // a duplicate of far
                "omega": ["key": "k"],             // no job id
            ] as [String: Any]], to: folder.fileURL(".earmark.json"))
            try write(entry(summary.rawValue), to: folder.fileURL(".earmark-summary.json"))
            #expect(MeetingDeletion.jobIDs(in: folder) == [far, near, call, extra, summary])
        }
    }

    @Test func jobIDsRestInScalarOrder() throws {
        try LibraryFixtures.withDirectory { dir in
            let folder = try meeting(in: dir)
            try write(["jobs": ["b": entry(near.rawValue), "a": entry(extra.rawValue)] as [String: Any]],
                      to: folder.fileURL(".earmark.json"))
            #expect(MeetingDeletion.jobIDs(in: folder) == [extra, near])
        }
    }

    @Test func noStateFilesGiveNoIDs() throws {
        try LibraryFixtures.withDirectory { dir in
            let folder = try meeting(in: dir)
            #expect(MeetingDeletion.jobIDs(in: folder).isEmpty)
            try Data("junk".utf8).write(to: folder.fileURL(".earmark.json"))
            try Data("junk".utf8).write(to: folder.fileURL(".earmark-summary.json"))
            #expect(MeetingDeletion.jobIDs(in: folder).isEmpty)
        }
    }

    @Test func deleteQueuesJobsThenRemovesFolder() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Meetings")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = try meeting(in: root)
        try write(["jobs": ["far": entry(far.rawValue)]], to: folder.fileURL(".earmark.json"))
        try write(entry(summary.rawValue), to: folder.fileURL(".earmark-summary.json"))
        let (queue, file) = queue(dir, root: root)

        let ids = try await MeetingDeletion.delete(folder, queue: queue)
        #expect(ids == [far, summary])
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(await queue.pending() == [far, summary])
        #expect(TestEnv.contents(root) == [file.lastPathComponent])
    }

    @Test func deleteWithNoJobsQueuesNothing() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try meeting(in: dir)
        let (queue, _) = queue(dir, root: dir)
        let ids = try await MeetingDeletion.delete(folder, queue: queue)
        #expect(ids.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(TestEnv.contents(dir).isEmpty)
    }

    @Test func unfinishedRecordingIsRefused() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try meeting(in: dir)
        try write(entry(summary.rawValue), to: folder.fileURL(".earmark-summary.json"))
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let (queue, _) = queue(dir, root: dir)
        #expect(MeetingDeletion.refusal(for: folder) == .stillRecording)
        await #expect(throws: MeetingEditError.stillRecording) { try await MeetingDeletion.delete(folder, queue: queue) }
        #expect(FileManager.default.fileExists(atPath: folder.url.path))
        #expect(await queue.pending().isEmpty)
    }

    @Test func missingFolderIsNotFound() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = MeetingFolder(url: dir.appendingPathComponent("gone"))
        let (queue, _) = queue(dir, root: dir)
        #expect(MeetingDeletion.refusal(for: folder) == .notFound)
        await #expect(throws: MeetingEditError.notFound) { try await MeetingDeletion.delete(folder, queue: queue) }
    }

    @Test func queueFailureKeepsMeeting() async throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try meeting(in: dir)
        try write(entry(summary.rawValue), to: folder.fileURL(".earmark-summary.json"))
        let (queue, file) = queue(dir, root: dir)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file.appendingPathComponent("keep"))
        await #expect(throws: MeetingEditError.couldNotDelete) { try await MeetingDeletion.delete(folder, queue: queue) }
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("transcript.json").path))
    }

    @Test func leftoversAreSwept() throws {
        try LibraryFixtures.withDirectory { dir in
            let keep = try meeting(in: dir)
            let leftover = try LibraryFixtures.meeting(".deleting-x", in: dir, files: ["a": Data("1".utf8)])
            let queueFile = PhoneMeetingsLocation.deletionQueue(root: dir)
            try Data("{}".utf8).write(to: queueFile)
            let other = try LibraryFixtures.meeting(".other", in: dir)
            MeetingDeletion.sweepLeftovers(in: dir)
            #expect(!FileManager.default.fileExists(atPath: leftover.path))
            #expect(FileManager.default.fileExists(atPath: queueFile.path))
            #expect(FileManager.default.fileExists(atPath: other.path))
            #expect(FileManager.default.fileExists(atPath: keep.url.path))
        }
    }

    @Test func leftoverFolderIsHiddenFromTheLibrary() throws {
        try LibraryFixtures.withDirectory { dir in
            _ = try meeting(in: dir)
            try LibraryFixtures.meeting(".deleting-\(UUID().uuidString)", in: dir,
                                        files: ["transcript.json": Data("{}".utf8)])
            let scan = try MeetingLibrary(roots: [MeetingsRoot(url: dir)], timeZone: SummaryHarness.utc).scan()
            #expect(scan.entries.count == 1)
        }
    }
}
