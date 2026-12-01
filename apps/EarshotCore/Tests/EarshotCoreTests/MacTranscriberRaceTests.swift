import Foundation
import Testing
import EarshotCore

/// Something else writes a transcript while earshot is writing its own.
struct MacTranscriberRaceTests {
    private let id = TestEnv.jobID

    private func text(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    @Test func pairAppearingAfterTheCheckIsKept() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json"), md = folder.fileURL("transcript.md")
        h.writeHook = { step in
            if step == .beforeJSON {
                try? Data("cli json".utf8).write(to: json)
                try? Data("cli md".utf8).write(to: md)
            }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(try text(json) == "cli json")
        #expect(try text(md) == "cli md")
        #expect(h.notices.isEmpty)
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.calls.contains("DELETE /v1/jobs/\(id.rawValue)"))
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func cliJSONLandingAfterOursSurvivesAMarkdownFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.writeHook = { step in
            if step == .betweenFiles {
                try? FileManager.default.removeItem(at: json)
                try? Data("cli json".utf8).write(to: json)
            }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(try text(json) == "cli json")
        #expect(h.notices.isEmpty)
    }

    @Test func markdownThatExistsKeepsBothFiles() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json"), md = folder.fileURL("transcript.md")
        h.writeHook = { step in
            if step == .betweenFiles { try? Data("cli md".utf8).write(to: md) }
        }
        h.scriptSingleDone(texts: ["ours"])
        await h.settle(h.transcriber())
        #expect(try text(md) == "cli md")
        #expect(try text(json).contains("ours"))
        #expect(h.notices.isEmpty)
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.calls.contains("DELETE /v1/jobs/\(id.rawValue)"))
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func skippedJobKeepsAPairTheCLIWroteMeanwhile() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json"), md = folder.fileURL("transcript.md")
        let counter = CallCounter()
        h.transport.setHandler { request in
            if request.method == .post { return JobScript.accepted(TestEnv.jobID) }
            if request.method == .delete { return JobScript.deleted() }
            if counter.bump("poll") == 1 {
                try Data("cli json".utf8).write(to: json)
                try Data("cli md".utf8).write(to: md)
            }
            return JobScript.job("skipped", error: "the audio is silent")
        }
        await h.settle(h.transcriber())
        #expect(try text(json) == "cli json")
        #expect(try text(md) == "cli md")
        #expect(h.notices.isEmpty)
        #expect(h.statuses(of: folder).last == .done)
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func skippedJobWithBlockedMarkdownLeavesNoJSONOnlyFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(!h.exists(folder, "transcript.json"))
        #expect(h.notices.isEmpty)
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
    }

    @Test func jsonRewrittenInPlaceSurvivesAMarkdownFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        // The CLI opens the file with "w": same inode, new bytes.
        h.writeHook = { step in
            guard step == .betweenFiles, let handle = try? FileHandle(forWritingTo: json) else { return }
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: Data("cli json".utf8))
            try? handle.close()
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(try text(json) == "cli json")
    }

    @Test func unsupportedLinkFallsBackToRename() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.linkFile = { _, _ in
            errno = ENOTSUP
            return -1
        }
        h.scriptSingleDone(texts: ["ours"])
        await h.settle(h.transcriber())
        #expect(try text(folder.fileURL("transcript.json")).contains("ours"))
        #expect(h.exists(folder, "transcript.md"))
        #expect(h.notices.count == 1)
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.sink.entries.contains { $0.message == "exclusive link unavailable, using rename" })
        #expect(TestEnv.contents(folder.url).allSatisfy { !$0.contains(".tmp-") })
    }

    @Test func fallbackRefusesAnExistingTarget() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        h.linkFile = { _, _ in
            errno = ENOTSUP
            return -1
        }
        h.writeHook = { step in
            if step == .beforeJSON { try? Data("cli json".utf8).write(to: json) }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(try text(json) == "cli json")
        #expect(h.notices.isEmpty)
        #expect(h.statuses(of: folder).last == .done)
        #expect(TestEnv.contents(folder.url).allSatisfy { !$0.contains(".tmp-") })
    }

    @Test func fileSwappedAfterTheRenameEndsAtThePublicName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        let dir = folder.url
        // The CLI replaced the path just before our rename: after it, the
        // hidden file we are about to check holds the CLI's bytes.
        h.writeHook = { step in
            guard step == .discarding else { return }
            let hidden = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.hasPrefix(".transcript.json.discard-") }
            for name in hidden { try? Data("cli json".utf8).write(to: dir.appendingPathComponent(name)) }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(try text(json) == "cli json")
        #expect(TestEnv.contents(folder.url).allSatisfy { !$0.contains(".discard-") })
    }

    @Test func swappedFileStaysHiddenWhenTheNameIsTaken() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        let dir = folder.url
        h.writeHook = { step in
            guard step == .discarding else { return }
            let hidden = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.hasPrefix(".transcript.json.discard-") }
            for name in hidden { try? Data("cli json".utf8).write(to: dir.appendingPathComponent(name)) }
            try? Data("newer cli json".utf8).write(to: json)
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(try text(json) == "newer cli json")
        let kept = TestEnv.contents(folder.url).filter { $0.hasPrefix(".transcript.json.discard-") }
        #expect(kept.count == 1)
        #expect(h.sink.entries.contains { $0.message == "kept a transcript file the app did not write" })
    }

    @Test func staleTemporariesAreSweptAndNothingElse() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let old = h.clock.now().addingTimeInterval(-3600)
        func make(_ name: String, modified: Date) throws {
            let url = folder.fileURL(name)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        try make(".transcript.json.tmp-OLD", modified: old)
        try make(".transcript.md.tmp-OLD", modified: old)
        try make(".transcript.json.tmp-NEW", modified: h.clock.now())
        try make(".transcript.json.discard-OLD", modified: old)
        try make(".notes.md.tmp-OLD", modified: old)
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        let names = TestEnv.contents(folder.url)
        #expect(!names.contains(".transcript.json.tmp-OLD"))
        #expect(!names.contains(".transcript.md.tmp-OLD"))
        #expect(names.contains(".transcript.json.tmp-NEW"))
        #expect(names.contains(".transcript.json.discard-OLD"))
        #expect(names.contains(".notes.md.tmp-OLD"))
    }

    // MARK: A second thread

    /// A small deterministic generator, so a failure repeats.
    private struct Seeded {
        var state: UInt64
        mutating func next(_ bound: UInt32) -> UInt32 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt32(truncatingIfNeeded: state >> 33) % bound
        }
    }

    private final class Finished: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        func signal() { semaphore.signal() }
        func wait() { semaphore.wait() }
    }

    private func join(_ finished: Finished) { finished.wait() }

    @Test func aCLIWriterRacingTheCleanupNeverLosesItsJSON() async throws {
        var random = Seeded(state: 20_261_201)
        for iteration in 0..<500 {
            let h = try MacTranscriberHarness()
            defer { h.cleanup() }
            let folder = try h.inPersonMeeting()
            let json = folder.fileURL("transcript.json")
            let blockMarkdown = iteration % 4 != 0
            if blockMarkdown {
                try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"),
                                                        withIntermediateDirectories: true)
            }
            let inPlace = random.next(2) == 0
            let delay = random.next(400)
            let finished = Finished()
            h.writeHook = { step in
                guard step == .betweenFiles else { return }
                let thread = Thread {
                    usleep(delay)
                    let data = Data("cli json".utf8)
                    if inPlace {
                        try? data.write(to: json)
                    } else {
                        try? data.write(to: json, options: .atomic)
                    }
                    finished.signal()
                }
                thread.start()
            }
            h.scriptSingleDone()
            await h.settle(h.transcriber())
            join(finished)
            if blockMarkdown {
                #expect(try text(json) == "cli json", "iteration \(iteration)")
            } else {
                #expect(h.exists(folder, "transcript.json"), "iteration \(iteration)")
            }
        }
    }
}
