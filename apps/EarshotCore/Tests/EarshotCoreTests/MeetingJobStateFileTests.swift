import Foundation
import Testing
import EarshotCore

struct MeetingJobStateFileTests {
    private let id = TestEnv.jobID
    private let t0 = Date(timeIntervalSince1970: 1_795_856_400)

    private func folder() throws -> URL { try RepoFiles.temporaryDirectory() }

    private func parsed(_ url: URL) throws -> NSDictionary {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary ?? [:]
    }

    private func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

    private var waiting: JobState {
        JobState(key: "ddb7cfc0ce7f9260", phase: .waiting, jobID: id, startedAt: t0, submittedAt: t0)
    }

    @Test func transcriptionShapeMatchesDesign() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        try store.save(waiting)
        let expected: NSDictionary = ["jobs": ["far": [
            "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01", "key": "ddb7cfc0ce7f9260", "phase": "waiting",
            "resubmits": 0, "started_at": "2026-11-28T09:00:00Z", "submitted_at": "2026-11-28T09:00:00Z",
        ]]]
        #expect(try parsed(store.fileURL) == expected)
        #expect(store.fileURL.lastPathComponent == ".earmark.json")
    }

    @Test func preservesOtherChannelsAndKeys() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let near: [String: Any] = ["job_id": "8d2e6b0c4a9f4e1d8c7b6a5f4e3d2c1b", "key": "abc", "submitted_at": "2026-11-28T10:00:00+01:00"]
        let before = try JSONSerialization.data(withJSONObject: ["jobs": ["near": near], "x": 1])
        let url = dir.appendingPathComponent(".earmark.json")
        try before.write(to: url)
        let store = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        try store.save(waiting)
        let after = try parsed(url)
        #expect(after["x"] as? Int == 1)
        let jobs = after["jobs"] as? NSDictionary
        #expect(jobs?["near"] as? NSDictionary == near as NSDictionary)
        #expect(jobs?["far"] != nil)
        // the CLI's near entry still loads through its own slot
        let nearStore = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "near"))
        #expect(try nearStore.load()?.jobID?.rawValue == "8d2e6b0c4a9f4e1d8c7b6a5f4e3d2c1b")
    }

    @Test func clearRemovesChannelThenFile() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let far = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        let near = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "near"))
        try far.save(waiting)
        try near.save(waiting)
        try far.clear()
        #expect(try far.load() == nil)
        #expect(try near.load() == waiting)
        try near.clear()
        #expect(!FileManager.default.fileExists(atPath: far.fileURL.path))
        try near.clear()  // missing file is fine
    }

    @Test func summaryShapeAndClear() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingJobStateFile(folder: dir, slot: .summary)
        try store.save(waiting)
        let expected: NSDictionary = [
            "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01", "key": "ddb7cfc0ce7f9260", "phase": "waiting",
            "resubmits": 0, "started_at": "2026-11-28T09:00:00Z", "submitted_at": "2026-11-28T09:00:00Z",
        ]
        #expect(try parsed(store.fileURL) == expected)
        #expect(store.fileURL.lastPathComponent == ".earmark-summary.json")
        try store.clear()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        try store.clear()
    }

    @Test func missingFileIsNil() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try MeetingJobStateFile(folder: dir, slot: .summary).load() == nil)
        #expect(try MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far")).load() == nil)
    }

    @Test func unreadableFileIsNil() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let far = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        for text in ["not json", "[]", #"{"jobs": []}"#, #"{"jobs": {"far": {"key": "k"}}}"#, #"{"jobs": {"far": 5}}"#] {
            try write(text, to: far.fileURL)
            #expect(try far.load() == nil, "\(text)")
        }
        let summary = MeetingJobStateFile(folder: dir, slot: .summary)
        for text in ["not json", "[]", #"{"key": "k"}"#] {
            try write(text, to: summary.fileURL)
            #expect(try summary.load() == nil, "\(text)")
        }
    }

    @Test func saveReplacesUnreadableFile() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let far = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        for text in ["not json", "[1]", #"{"jobs": 3}"#] {
            try write(text, to: far.fileURL)
            try far.save(waiting)
            #expect(try far.load() == waiting, "\(text)")
        }
        let summary = MeetingJobStateFile(folder: dir, slot: .summary)
        try write("garbage", to: summary.fileURL)
        try summary.save(waiting)
        #expect(try summary.load() == waiting)
    }

    @Test func saveLeavesNoTempFile() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingJobStateFile(folder: dir, slot: .transcription(channel: "far"))
        for _ in 0..<3 { try store.save(waiting) }
        #expect(TestEnv.contents(dir) == [".earmark.json"])
        let summary = MeetingJobStateFile(folder: dir, slot: .summary)
        for _ in 0..<3 { try summary.save(waiting) }
        #expect(Set(TestEnv.contents(dir)) == [".earmark.json", ".earmark-summary.json"])
    }

    @Test func loadReturnsWhatWasSaved() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let failure = JobFailure(reason: .refused, detail: "no \u{e9}", status: 422)
        for slot in [MeetingJobStateFile.Slot.transcription(channel: "far"), .transcription(channel: "near"), .summary] {
            let store = MeetingJobStateFile(folder: dir, slot: slot)
            for phase in JobPhase.allCases {
                let state = JobState(key: "k1", phase: phase,
                                     jobID: [.submitting, .failed].contains(phase) ? nil : id,
                                     startedAt: t0, submittedAt: nil, resubmits: 1,
                                     failure: phase == .failed ? failure : nil)
                try store.save(state)
                #expect(try store.load() == state, "\(slot) \(phase)")
            }
        }
    }

    @Test func stateFilesHoldNoSecretsOrText() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let transcript = "[00:00:01] YOU: distinctive-transcript-words\n"
        let instructions = "distinctive instructions for the summary"
        let glossary = "distinctive-glossary-term"
        let far = MeetingJobStateFile(folder: h.dir, slot: .transcription(channel: "far"))
        let summary = MeetingJobStateFile(folder: h.dir, slot: .summary)
        let seen = SeenFiles()
        let watch: @Sendable (JobProgress) -> Void = { _ in seen.snapshot(h.dir) }

        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner(options: TranscriptionOptions(initialPrompt: glossary), store: far)
            .run(progress: watch)
        h.transport.enqueue(JobScript.accepted(status: "queued"))
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: "notes"))
        _ = try await h.summaryRunner(transcript: transcript, instructions: instructions, store: summary)
            .run(progress: watch)
        for data in seen.all {
            let text = String(decoding: data, as: UTF8.self)
            for secret in [TestEnv.tokenText, transcript, "distinctive-transcript-words", instructions, glossary] {
                #expect(!text.contains(secret))
            }
        }
        #expect(seen.all.count >= 2)
    }

    @Test func runnerWorksOnMeetingFolder() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let far = MeetingJobStateFile(folder: h.dir, slot: .transcription(channel: "far"))
        let phases = PhaseBox()
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        h.transport.enqueue(JobScript.deleted())
        let runner = h.transcriptionRunner(store: far)
        let outcome = try await runner.run(progress: { _ in phases.add((try? far.load())?.phase) })
        guard case .finished(_, let state) = outcome else { Issue.record("not finished"); return }
        #expect(phases.values.contains(.waiting))
        #expect(FileManager.default.fileExists(atPath: far.fileURL.path))
        let report = try await runner.finish(state)
        #expect(report == .deleted)
        #expect(!FileManager.default.fileExists(atPath: far.fileURL.path))
    }
}

private final class PhaseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [JobPhase?] = []
    func add(_ p: JobPhase?) { lock.withLock { items.append(p) } }
    var values: [JobPhase?] { lock.withLock { items } }
}

/// File bytes seen at each progress event.
private final class SeenFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Data] = []
    func snapshot(_ dir: URL) {
        for name in [".earmark.json", ".earmark-summary.json"] {
            if let data = try? Data(contentsOf: dir.appendingPathComponent(name)) {
                lock.withLock { items.append(data) }
            }
        }
    }
    var all: [Data] { lock.withLock { items } }
}
