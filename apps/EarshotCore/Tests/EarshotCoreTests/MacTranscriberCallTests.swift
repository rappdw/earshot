import Foundation
import Testing
import EarshotCore

struct MacTranscriberCallTests {
    private let id = TestEnv.jobID

    /// Notes, at DELETE time, whether transcript.json already existed.
    private final class DeleteWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [Bool] = []
        func record(_ value: Bool) { lock.withLock { seen.append(value) } }
        var transcriptExisted: [Bool] { lock.withLock { seen } }
    }

    // MARK: Route and settings

    @Test func callGoesToCallsWithSettings() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(glossary: "  Kubernetes, Alex ", language: "DE")
        _ = try h.callMeeting()
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(Array(h.calls.prefix(2)) == ["GET /v1/whoami", "POST /v1/calls"])
        #expect(!h.calls.contains("POST /v1/transcriptions"))
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        let names = try h.partNames(ofRequestAt: post)
        #expect(names == ["initial_prompt", "language", "harmonize", "near", "far"])
        #expect(try h.partText("initial_prompt", ofRequestAt: post) == "Kubernetes, Alex")
        #expect(try h.partText("language", ofRequestAt: post) == "de")
        #expect(try h.partText("harmonize", ofRequestAt: post) == "false")
    }

    @Test func oldServerShowsReasonAndUploadsNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.1"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.calls == ["GET /v1/whoami"])
        let version = EarmarkAPIVersion(major: 1, minor: 1)
        let status = TranscriptionStatus.failed(.callsUnsupported(serverVersion: version))
        #expect(h.statuses(of: folder).last == status)
        #expect(status.text(for: .mac) == "Failed: " + CallsUnsupportedError(serverVersion: version).description)
        let saved = h.callState(folder)
        #expect(saved?.phase == .submitting)
        #expect(saved?.failure == nil)

        await h.settle(transcriber)
        #expect(h.calls == ["GET /v1/whoami"])

        try h.scriptCallDone()
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    // MARK: Results

    @Test func callResultMatchesTheMixFixture() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(userName: "Alex", language: "en")
        h.clock.set(now: Date(timeIntervalSince1970: 1_796_027_400))   // 2026-11-30T08:30:00Z
        let folder = try h.callMeeting(title: "Weekly sync")
        try h.scriptCallDone()
        let plusOne = try #require(TimeZone(secondsFromGMT: 3600))
        let transcriber = h.transcriber(timeZone: plusOne)
        await h.settle(transcriber)
        let json = try Data(contentsOf: folder.fileURL("transcript.json"))
        let markdown = try Data(contentsOf: folder.fileURL("transcript.md"))
        let expectedJSON = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
        let expectedMarkdown = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.md"))
        #expect(json == expectedJSON)
        #expect(markdown == expectedMarkdown)
    }

    @Test func jobDeletedAfterTranscriptExists() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let watch = DeleteWatch()
        let transcript = folder.fileURL("transcript.json")
        let server = CallScript.Happy()
        h.transport.setHandler { request in
            if request.method == .delete {
                watch.record(FileManager.default.fileExists(atPath: transcript.path))
            }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        #expect(watch.transcriptExisted == [true])
        #expect(h.calls.filter { $0.hasPrefix("DELETE") }.count == 1)
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.exists(folder, "transcript.md"))
    }

    @Test func notifiedOnceWithTheKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(title: "Weekly sync")
        try h.scriptCallDone()
        let key = try h.callKey(folder)
        await h.settle(h.transcriber())
        #expect(h.notices.map(\.identifier) == ["earshot.transcript." + key])
        #expect(!h.notices[0].identifier.contains("Weekly"))
        #expect(!TranscriptReadyNotice.body.contains("Weekly"))
    }

    @Test func noNotificationOnFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.error(422, "no"))
        await h.settle(h.transcriber())
        #expect(h.notices.isEmpty)
    }

    @Test func secondPassAfterDoneDoesNothingMore() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.scriptCallDone()
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let before = h.calls.count
        await h.settle(transcriber)
        #expect(h.calls.count == before)
        #expect(h.notices.count == 1)
        #expect(h.statuses(of: folder).last == .done)
    }

    // MARK: Skipped channels

    @Test func skippedFarShowsCallChannelSilent() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("done"))
        h.transport.enqueue(h.callTranscript(farSkipped: true))
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let item = try #require(h.lastItem(folder))
        #expect(item.status == .done)
        #expect(item.notices == ["The call channel was silent."])
        let shown = await transcriber.items()
        #expect(shown.first?.notices == ["The call channel was silent."])
        await h.settle(transcriber)
        #expect(h.lastItem(folder)?.notices == ["The call channel was silent."])
    }

    @Test func skippedNearShowsMicrophoneSilent() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("done"))
        h.transport.enqueue(h.callTranscript(nearSkipped: true))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        #expect(h.lastItem(folder)?.notices == ["Your microphone was silent."])
    }

    @Test func finishedLaterShowsNoticeFromFile() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        // A transcript with a far skip on disk, and the state the quit left.
        let skipped = EarmarkTranscript(
            segments: [.init(start: 0.0, end: 1.0, text: "hi", channel: "near")], warnings: [],
            channels: CallChannels(near: CallChannelReport(status: .transcribed, language: "en", durationSeconds: 1.0),
                                   far: CallChannelReport(status: .skipped, reason: "silent (peak -91.0 dB)")))
        try folder.writeTranscript(folder.makeCallTranscript(skipped, userName: nil, requestedLanguage: nil,
                                                             generatedAt: "2026-11-30T09:30:00+01:00"))
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .deleting)
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let item = try #require(h.lastItem(folder))
        #expect(item.status == .done)
        #expect(item.notices == ["The call channel was silent."])
    }

    @Test func skippedCallIsAFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("skipped", error: "silent on both channels"))
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.jobFailed(detail: "silent on both channels")))
        #expect(!h.exists(folder, "transcript.json"))
        #expect(h.callState(folder)?.phase == .failed)
        #expect(h.notices.isEmpty)
        // Stable within the run: a plain pass shows the same and sends nothing.
        let before = h.calls.count
        await h.settle(transcriber)
        #expect(h.calls.count == before)
        #expect(h.statuses(of: folder).last == .failed(.jobFailed(detail: "silent on both channels")))
    }
}
