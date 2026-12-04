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

    @Test func heldLinkIsReleasedWhenOurJSONIsGoneBeforeTheCleanup() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.writeHook = { step in
            if step == .betweenFiles { try? FileManager.default.removeItem(at: json) }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        let names = TestEnv.contents(folder.url)
        #expect(names.allSatisfy { !$0.contains(".transcript.json.tmp-") }, "\(names)")
        #expect(!names.contains("transcript.json"))
    }

    @Test func heldLinkIsReleasedWhenTheSwappedFileIsLinkedBack() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        let dir = folder.url
        h.writeHook = { step in
            guard step == .discarding else { return }
            let hidden = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.hasPrefix(".transcript.json.discard-") }
            for name in hidden { try? Data("cli json".utf8).write(to: dir.appendingPathComponent(name)) }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(try text(folder.fileURL("transcript.json")) == "cli json")
        let names = TestEnv.contents(folder.url)
        #expect(names.allSatisfy { !$0.contains(".transcript.json.tmp-") }, "\(names)")
    }

    @Test func heldLinkIsReleasedWhenTheSwappedFileStaysHidden() async throws {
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
        let names = TestEnv.contents(folder.url)
        #expect(names.filter { $0.hasPrefix(".transcript.json.discard-") }.count == 1)
        #expect(names.allSatisfy { !$0.contains(".transcript.json.tmp-") }, "\(names)")
    }

    // MARK: A writer that follows our file to its current path

    private func following(_ h: MacTranscriberHarness, _ folder: MeetingFolder,
                           lookUp: Set<MacTranscriptWriteStep>, resolve: Set<MacTranscriptWriteStep>,
                           finishAt: Set<MacTranscriptWriteStep> = [])
        throws -> PathFollowingAtomicWriter {
        let writer = PathFollowingAtomicWriter(target: folder.fileURL("transcript.json"))
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.writeHook = { step in
            if lookUp.contains(step) { writer.lookUp() }
            if resolve.contains(step) { writer.resolvePath() }
            if finishAt.contains(step) { writer.finish(Data("cli json".utf8)) }
        }
        return writer
    }

    private func expectKept(_ h: MacTranscriberHarness, _ folder: MeetingFolder) throws {
        #expect(try text(folder.fileURL("transcript.json")) == "cli json")
        let names = TestEnv.contents(folder.url)
        #expect(names.allSatisfy { !$0.contains(".discard-") }, "\(names)")
        #expect(names.allSatisfy { !$0.contains(".transcript.json.tmp-") }, "\(names)")
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(h.notices.isEmpty)
    }

    @Test func aWriterFollowingOurFileToItsHiddenNameKeepsItsJSON() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let writer = try following(h, folder, lookUp: [.betweenFiles], resolve: [.discarding])
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        writer.finish(Data("cli json".utf8))
        #expect(writer.resolvedPath == folder.fileURL("transcript.json").path)
        try expectKept(h, folder)
    }

    @Test func aFollowingWriterFinishingBeforeOurCheckIsKept() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let writer = PathFollowingAtomicWriter(target: folder.fileURL("transcript.json"))
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.writeHook = { step in
            if step == .betweenFiles { writer.lookUp() }
            if step == .discarding {
                writer.resolvePath()
                writer.finish(Data("cli json".utf8))
            }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        try expectKept(h, folder)
    }

    @Test func aFollowingWriterLookingUpAfterOurRenameWritesThePublicName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let writer = try following(h, folder, lookUp: [.discarding], resolve: [.discarding])
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        writer.finish(Data("cli json".utf8))
        #expect(writer.resolvedPath == folder.fileURL("transcript.json").path)
        try expectKept(h, folder)
    }

    private func linkCount(_ url: URL) -> UInt64? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return UInt64(info.st_nlink)
    }

    @Test func ourPublishedTranscriptHasOneLinkAndNoTemporary() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .done)
        #expect(linkCount(folder.fileURL("transcript.json")) == 1)
        #expect(TestEnv.contents(folder.url).allSatisfy { !$0.contains(".tmp-") })
    }

    @Test func ourTranscriptKeptWhenMarkdownExistsHasOneLink() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let md = folder.fileURL("transcript.md")
        h.writeHook = { step in
            if step == .betweenFiles { try? Data("cli md".utf8).write(to: md) }
        }
        h.scriptSingleDone(texts: ["ours"])
        await h.settle(h.transcriber())
        #expect(try text(folder.fileURL("transcript.json")).contains("ours"))
        #expect(linkCount(folder.fileURL("transcript.json")) == 1)
        #expect(TestEnv.contents(folder.url).allSatisfy { !$0.contains(".tmp-") })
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
        private let lock = NSLock()
        private var started = false
        func signal() { semaphore.signal() }
        /// Records that a writer thread was started; `waitIfStarted` then waits for it.
        func markStarted() { lock.lock(); started = true; lock.unlock() }
        func waitIfStarted() {
            lock.lock(); let wasStarted = started; lock.unlock()
            if wasStarted { semaphore.wait() }
        }
    }

    /// A file descriptor opened the way an in-place write opens it: O_TRUNC, so
    /// the truncation happens when open returns.
    private final class OpenFile: @unchecked Sendable {
        private let descriptor: Int32
        init?(truncating url: URL) {
            let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            if fd < 0 { return nil }
            descriptor = fd
        }
        func writeAndClose(_ data: Data) {
            data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let n = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                    if n <= 0 { break }
                    offset += n
                }
            }
            close(descriptor)
        }
    }

    /// How the CLI's write is placed against our cleanup.
    ///
    /// DESIGN 4.11 guarantees the CLI's json for every timing below. An in-place
    /// writer (`Data.write` without `.atomic` is `open(O_TRUNC)` then `write`)
    /// that has returned from open() has truncated our inode, so our byte compare
    /// fails and the file is linked back; its later writes land in it safely. An
    /// atomic writer never opens our inode. The one loss is the accepted residual
    /// (step 20, corrected in step 20a): a writer still inside open(), which
    /// resolved the path to our inode before our rename and truncates after our
    /// compare. No timing here produces it.
    private enum Writer: String, CaseIterable {
        /// Atomic (temporary file, rename), racing from before md is attempted.
        case atomicConcurrent
        /// In place, completed before our md attempt and cleanup begin.
        case inPlaceBefore
        /// In place, started once our json is renamed aside, racing the rest of the cleanup.
        case inPlaceAfter
        /// In place, done synchronously inside the `.discarding` hook (name absent).
        case inPlaceInDiscarding
        /// Opened and truncated before our md attempt, written later from a thread.
        case openedThenWrittenFromThread
        /// Opened and truncated before our md attempt, written inside `.discarding`
        /// (after our rename, before our compare).
        case openedThenWrittenInDiscarding
    }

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
            // With md free nothing of ours is removed, so any writer may race it.
            let mode: Writer = blockMarkdown
                ? Writer.allCases[Int(random.next(UInt32(Writer.allCases.count)))]
                : (random.next(2) == 0 ? .atomicConcurrent : .inPlaceAfter)
            let delay = random.next(400)
            let finished = Finished()
            let data = Data("cli json".utf8)
            let opened = OpenBox()
            @Sendable func startWriter(inPlace: Bool) {
                finished.markStarted()
                Thread {
                    usleep(delay)
                    if inPlace { try? data.write(to: json) } else { try? data.write(to: json, options: .atomic) }
                    finished.signal()
                }.start()
            }
            h.writeHook = { step in
                switch (mode, step) {
                case (.atomicConcurrent, .betweenFiles): startWriter(inPlace: false)
                case (.inPlaceBefore, .betweenFiles): try? data.write(to: json)
                case (.inPlaceAfter, .discarding): startWriter(inPlace: true)
                case (.inPlaceAfter, .betweenFiles) where !blockMarkdown: startWriter(inPlace: true)
                case (.inPlaceInDiscarding, .discarding): try? data.write(to: json)
                case (.openedThenWrittenFromThread, .betweenFiles):
                    opened.file = OpenFile(truncating: json)
                    finished.markStarted()
                    Thread {
                        usleep(delay)
                        opened.file?.writeAndClose(data)
                        finished.signal()
                    }.start()
                case (.openedThenWrittenInDiscarding, .betweenFiles):
                    opened.file = OpenFile(truncating: json)
                case (.openedThenWrittenInDiscarding, .discarding):
                    opened.file?.writeAndClose(data)
                default: break
                }
            }
            h.scriptSingleDone()
            await h.settle(h.transcriber())
            finished.waitIfStarted()
            let listing = TestEnv.contents(folder.url).sorted()
            let context = "iteration \(iteration), writer \(mode.rawValue), delay \(delay)us, "
                + "md blocked \(blockMarkdown), folder \(listing)"
            if blockMarkdown {
                let present = h.exists(folder, "transcript.json")
                #expect(present, "transcript.json is missing: \(context)")
                if present { #expect(try text(json) == "cli json", "\(context)") }
                #expect(!listing.contains { $0.hasPrefix(".transcript.json.discard-") },
                        "a discard file was left: \(context)")
            } else {
                #expect(h.exists(folder, "transcript.json"), "transcript.json is missing: \(context)")
            }
        }
    }

    private final class OpenBox: @unchecked Sendable {
        var file: OpenFile?
    }
}
