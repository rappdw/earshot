import Foundation
import Testing
import EarshotCore

struct TranscribeAgainLibraryTests {
    private let id = TestEnv.jobID

    private func replace(_ h: MacTranscriberHarness, _ folder: MeetingFolder) async throws {
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await h.settle(h.transcriber())
    }

    @Test func scanCountsAndFlagsAreUnchanged() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(notes: "notes\n")
        let before = try h.scan()
        try h.requestTranscribeAgain(folder)
        try Data("abc".utf8).write(to: folder.fileURL(".earshot-earlier-notes"))
        try Data("x".utf8).write(to: folder.fileURL("earlier-transcript-2.json"))
        let after = try h.scan()
        #expect(after == before)
        #expect(MacLibrarySidebarItem.items(for: after) == MacLibrarySidebarItem.items(for: before))
        #expect(after.problems.isEmpty)
    }

    @Test func searchIgnoresKeptCopies() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data("# Transcript\n\n**[00:00:01] A:** zymurgy\n".utf8).write(to: folder.fileURL("earlier-transcript.md"))
        try LibraryFixtures.transcriptJSON(segments: [("A", 1, "zymurgy")]).write(to: folder.fileURL("earlier-transcript.json"))
        let result = try LibrarySearch.search("zymurgy", in: try h.scan().entries)
        #expect(result.hitCount == 0)
        #expect(result.results.isEmpty)
    }

    @Test func searchFindsTheNewWordsAtOnce() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try LibraryFixtures.transcriptJSON(segments: [("YOU", 1, "zymurgy talk")]).write(to: folder.fileURL("transcript.json"))
        try Data("# Transcript\n\n**[00:00:01] YOU:** zymurgy talk\n".utf8).write(to: folder.fileURL("transcript.md"))
        #expect(try LibrarySearch.search("zymurgy", in: try h.scan().entries).hitCount == 1)
        #expect(try LibrarySearch.search("morning", in: try h.scan().entries).hitCount == 0)
        try await replace(h, folder)
        #expect(h.isFromMix(folder))
        let entries = try h.scan().entries
        #expect(try LibrarySearch.search("morning", in: entries).hitCount >= 1)
        // The old words are only in the kept copies, which search never reads.
        #expect(try LibrarySearch.search("zymurgy", in: entries).hitCount == 0)
        #expect(String(decoding: try #require(h.bytes(folder, "earlier-transcript.json")), as: UTF8.self)
            .contains("zymurgy"))
    }

    @Test func pendingIgnoresAWaitingMeeting() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let none = try h.callMeeting(title: "Needs transcript")
        try h.requestTranscribeAgain(folder)
        let entries = try h.scan().entries
        let pending = LibraryPending.select(from: entries, now: h.clock.now().addingTimeInterval(86_400 * 365),
                                            includeIgnored: true, recording: [])
        #expect(pending.meetings.map(\.entry.folder.name) == [none.name])
    }

    @Test func bundleLeavesThemOut() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(notes: "notes\n")
        try h.requestTranscribeAgain(folder)
        try folder.recordEarlierNotes()
        try Data("x".utf8).write(to: folder.fileURL("earlier-transcript-2.md"))
        let out = h.dir.appendingPathComponent("export.zip")
        try MeetingBundle.export(folder, includeAudio: true, to: out)
        let names = try MeetingBundle.inspect(at: out).entries.map(\.file.rawValue)
        #expect(Set(names).isSubset(of: Set(MeetingBundleFile.allCases.map(\.rawValue))))
        #expect(names.contains("transcript.json"))
        #expect(!names.contains { $0.contains("earlier") || $0.hasPrefix(".earshot") })
        #expect(!MeetingBundleFile.allCases.map(\.rawValue).contains { $0.contains("earlier") })
    }

    @Test func moveCarriesThem() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(context: "business", notes: "notes\n")
        let old = h.bytes(folder, "transcript.json")
        try h.requestTranscribeAgain(folder)
        try folder.recordEarlierNotes()
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog(), transport: h.transport)
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        let moved = try await mover.move(key: h.id(folder), to: .context(.personal))
        let target = try #require(h.folder(moved.newKey))
        #expect(h.exists(target, "earlier-transcript.json") && h.exists(target, "earlier-transcript.md"))
        #expect(h.exists(target, ".earshot-transcribe-again"))
        #expect(h.exists(target, ".earshot-earlier-notes"))
        // The transcriber replaces at the new key.
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.isFromMix(target))
        #expect(h.bytes(target, "earlier-transcript.json") == old)
        #expect(!h.exists(target, ".earshot-transcribe-again"))
    }

    @Test func deleteRecordingKeepsThemAfterwards() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try await replace(h, folder)
        let removed = try MeetingAudioRemoval.removeAudio(folder, context: .business, timeZone: MacTranscriberHarness.utc)
        #expect(removed == 2)
        #expect(h.keptNames(folder) == ["earlier-transcript.json", "earlier-transcript.md"])
        #expect(h.exists(folder, "transcript.json"))
    }
}
