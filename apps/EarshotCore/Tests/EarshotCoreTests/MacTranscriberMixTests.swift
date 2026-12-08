import Foundation
import Testing
import EarshotCore

struct MacTranscriberMixTests {
    private let id = TestEnv.jobID
    private static let oldID = JobID("0123456789abcdef0123456789abcdef")!

    private func take(_ h: MacTranscriberHarness, _ transcriber: MacTranscriber, _ folder: MeetingFolder) async {
        await transcriber.transcribe(id: h.id(folder))
        await transcriber.waitForIdle()
    }

    private func convertFolders(_ h: MacTranscriberHarness) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: h.staging.path)) ?? [])
            .filter { $0.hasPrefix(UploadConversion.folderPrefix) }
    }

    /// The names inside the convert folders when a POST arrives.
    private final class PostWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [[String]] = []
        func add(_ value: [String]) { lock.withLock { seen.append(value) } }
        var all: [[String]] { lock.withLock { seen } }
    }

    private func samples(_ count: Int, _ amplitude: Float) -> [Float] {
        (0..<count).map { amplitude * Float(sin(Double($0) * 0.3)) }
    }

    /// A call answer with the given near and far lines.
    private func answer(near: [(Double, Double, String)], far: [(Double, Double, String)]) -> HTTPResponse {
        func segment(_ line: (Double, Double, String), _ channel: String) -> [String: Any] {
            ["start": line.0, "end": line.1, "text": line.2, "channel": channel]
        }
        func channel() -> [String: Any] {
            ["status": "transcribed", "reason": NSNull(), "language": "en", "duration_s": 8.0, "peak_dbfs": -6.0]
        }
        let object: [String: Any] = [
            "job_id": TestEnv.jobID.rawValue, "language": "en", "duration_s": 8.0,
            "segments": near.map { segment($0, "near") } + far.map { segment($0, "far") },
            "warnings": [String](), "channels": ["near": channel(), "far": channel()],
            "harmonize": ["enabled": false, "dropped": 0],
        ]
        return .json(200, JobScript.body(object))
    }

    // MARK: What is sent

    @Test func macCallSendsTheMix() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(nearBytes: 6000, farBytes: 4000)
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(id.rawValue)",
                            "GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        let parts = try h.parts(ofRequestAt: post)
        #expect(parts.map(\.name) == ["initial_prompt", "language", "harmonize", "near", "far"]
                || parts.map(\.name) == ["harmonize", "near", "far"])
        #expect(try h.partText("harmonize", ofRequestAt: post) == "false")
        let near = try #require(parts.first { $0.name == "near" })
        let far = try #require(parts.first { $0.name == "far" })
        #expect(near.filename == "near.wav")
        #expect(near.headers["Content-Type"] == "audio/wav")
        let wav = try #require(WAVBytes(near.body))
        #expect(wav.sampleRate == 16_000 && wav.channels == 1 && wav.bitsPerSample == 16)
        #expect(wav.samples.count == max(3000, 2000))
        #expect(near.body.count == 44 + 2 * 3000)
        #expect(far.filename == "far_remote.flac")
        let farBytes = try Data(contentsOf: folder.fileURL("far_remote.flac"))
        #expect(far.body == farBytes)
        // The mix is the sum of the two files (scaled when it would clip).
        let a = FakeCallAudio.pcm16(try Data(contentsOf: folder.fileURL("near_me.flac")))
        let b = FakeCallAudio.pcm16(try Data(contentsOf: folder.fileURL("far_remote.flac")))
        let peak = (0..<3000).map { abs(a[$0] + ($0 < b.count ? b[$0] : 0)) }.max() ?? 0
        let k = CallMix.scale(forPeak: peak)
        #expect(k < 1)
        #expect(wav.samples[0] == CallMix.pcm16((a[0] + b[0]) * k))
        #expect(wav.samples[2999] == CallMix.pcm16(a[2999] * k))
    }

    @Test func savedKeyIsTheMixKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(failure: CancellationError())
        await h.settle(h.transcriber())
        let saved = try #require(h.callState(folder))
        let mixKey = try h.callKey(folder)
        let oldKey = try h.oldCallKey(folder)
        #expect(saved.key == mixKey)
        #expect(saved.key != oldKey)
        #expect(saved.phase == .waiting)
    }

    @Test func cliCallSendsTheMixAndConvertedFar() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let fake = FakeCallAudio()
        try scriptConverted(h)
        await take(h, h.transcriber(converter: FakeUploadConverter(), callAudio: fake), folder)
        #expect(Array(h.calls.prefix(3)) == ["GET /v1/whoami", "GET /v1/whoami", "POST /v1/calls"])
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        let parts = try h.parts(ofRequestAt: post)
        let near = try #require(parts.first { $0.name == "near" })
        let far = try #require(parts.first { $0.name == "far" })
        #expect(far.filename == "far.flac")
        #expect(far.body == Data("fLaC-converted:far_remote.wav".utf8))
        #expect(near.filename == "near.wav")
        #expect(WAVBytes(near.body)?.sampleRate == 16_000)
        // The mix is made from the originals, not from the converted far.
        #expect(Set(fake.opened) == ["near_me.wav", "far_remote.wav"])
        #expect(folder.audio(.near)?.lastPathComponent == "near_me.wav")
        #expect(convertFolders(h).isEmpty)
    }

    private func scriptConverted(_ h: MacTranscriberHarness) throws {
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
    }

    @Test func oldServerDecodesNothingForACLICall() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let fake = FakeCallAudio()
        let converter = FakeUploadConverter()
        h.transport.enqueue(CallScript.whoami("1.1"))
        await take(h, h.transcriber(converter: converter, callAudio: fake), folder)
        #expect(h.calls == ["GET /v1/whoami"])
        #expect(fake.openCount == 0)
        #expect(converter.calls.isEmpty)
        #expect(convertFolders(h).isEmpty)
    }

    @Test func meetingFolderOnlyGainsTheTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let names = h.listing(folder)
        var before: [String: Data] = [:]
        var times: [String: Date] = [:]
        for name in names {
            before[name] = try Data(contentsOf: folder.fileURL(name))
            times[name] = try FileManager.default.attributesOfItem(atPath: folder.fileURL(name).path)[.modificationDate] as? Date
        }
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.listing(folder) == (names + ["transcript.json", "transcript.md"]).sorted())
        for name in names {
            #expect(try Data(contentsOf: folder.fileURL(name)) == before[name])
            let date = try FileManager.default.attributesOfItem(atPath: folder.fileURL(name).path)[.modificationDate] as? Date
            #expect(date == times[name])
        }
    }

    // MARK: The mix is temporary

    private func postWatchHandler(_ h: MacTranscriberHarness, _ watch: PostWatch, status: Int?) {
        let staging = h.staging
        h.transport.setHandler { request in
            switch (request.method, request.url.path) {
            case (.get, "/v1/whoami"): return CallScript.whoami("1.3")
            case (.post, _):
                var files: [String] = []
                for name in ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [])
                where name.hasPrefix(UploadConversion.folderPrefix) {
                    files += (try? FileManager.default.contentsOfDirectory(
                        atPath: staging.appendingPathComponent(name).path)) ?? []
                }
                watch.add(files)
                return status.map { JobScript.error($0, "too large") } ?? JobScript.accepted()
            default:
                if request.url.path.hasSuffix("/transcript") { return try CallScript.transcript() }
                if request.method == .delete { return JobScript.deleted() }
                return CallScript.job("done")
            }
        }
    }

    @Test func mixFolderGoneAfterUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.callMeeting()
        let watch = PostWatch()
        postWatchHandler(h, watch, status: nil)
        await h.settle(h.transcriber())
        #expect(watch.all == [["near.wav"]])
        #expect(convertFolders(h).isEmpty)
    }

    @Test func mixFolderGoneAfterFailedUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let watch = PostWatch()
        postWatchHandler(h, watch, status: 413)
        await h.settle(h.transcriber())
        #expect(watch.all == [["near.wav"]])
        #expect(convertFolders(h).isEmpty)
        let status = try #require(h.statuses(of: folder).last)
        #expect(status.canRetry)
    }

    // MARK: Labels

    @Test func textOnlyYouAndRemote() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(userName: "Alex", language: "en")
        let folder = try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("done"))
        h.transport.enqueue(answer(
            near: [(0, 6, "one two three four five six seven eight nine"), (8, 10, "good morning everyone")],
            far: [(0, 6, "something else entirely different"), (8, 10, "good morning everyone")]))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let doc = try #require(try folder.readTranscript())
        #expect(doc.segments.map(\.speaker) == ["Alex", "REMOTE"])
        #expect(doc.segments.map(\.channel) == ["near", "far"])
        #expect(doc.isFromMix)
        #expect(doc.warnings == [TranscriptDocument.textOnlyWarning])
    }

    @Test func silentMicrophoneShowsNotice() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let fake = FakeCallAudio(.samples(["near_me.flac": [Float](repeating: 0, count: 60_000),
                                           "far_remote.flac": samples(60_000, 0.4)]))
        try h.scriptCallDone()
        await h.settle(h.transcriber(callAudio: fake))
        #expect(h.lastItem(folder)?.notices == ["Your microphone was silent."])
        let doc = try #require(try folder.readTranscript())
        #expect(!doc.segments.isEmpty)
        #expect(doc.segments.allSatisfy { $0.speaker == "REMOTE" })
        #expect(doc.channels.skipped["near"] == "silent (no signal)")
        #expect(doc.warnings.isEmpty)
    }

    @Test func unreadableAudioAtAnswerStillWritesTheTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        // The mix reads the file twice; the analysis is the third open.
        let fake = FakeCallAudio(.fail(names: ["near_me.flac"], onPass: 3))
        try h.scriptCallDone()
        await h.settle(h.transcriber(callAudio: fake))
        let doc = try #require(try folder.readTranscript())
        #expect(doc.warnings == [TranscriptDocument.textOnlyWarning])
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.notices.count == 1)
        #expect(h.sink.entries.map(\.message).contains("call audio could not be analysed"))
    }

    // MARK: Launch

    private func handlerForOldJob(_ h: MacTranscriberHarness) {
        let server = CallScript.Happy()
        h.transport.setHandler { request in try server.handle(request) }
    }

    @Test func oldWayJobAtLaunchIsResentFromTheMix() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.oldCallKey(folder), phase: .waiting, jobID: Self.oldID)
        handlerForOldJob(h)
        await h.settle(h.transcriber())
        #expect(!h.calls.contains("GET /v1/jobs/\(Self.oldID.rawValue)/transcript"))
        #expect(!h.calls.contains("GET /v1/jobs/\(Self.oldID.rawValue)"))
        #expect(h.calls.contains("DELETE /v1/jobs/\(Self.oldID.rawValue)"))
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        let post = try #require(h.indexOfRequest("POST /v1/calls"))
        #expect(try h.partText("harmonize", ofRequestAt: post) == "false")
        let doc = try #require(try folder.readTranscript())
        #expect(doc.isFromMix)
    }

    @Test func mixJobAtLaunchResumesWithoutRebuilding() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .waiting)
        let fake = FakeCallAudio()
        handlerForOldJob(h)
        await h.settle(h.transcriber(callAudio: fake))
        #expect(!h.calls.contains("POST /v1/calls"))
        #expect(fake.openCount == 2)
        #expect(Set(fake.opened) == ["near_me.flac", "far_remote.flac"])
        let doc = try #require(try folder.readTranscript())
        #expect(doc.isFromMix)
        #expect(convertFolders(h).isEmpty)
    }

    @Test func transcribedCallIsLeftAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let old = EarmarkTranscript(
            segments: [.init(start: 0, end: 1, text: "hi there", channel: "near")], warnings: [],
            channels: CallChannels(near: CallChannelReport(status: .transcribed, language: "en", durationSeconds: 1),
                                   far: CallChannelReport(status: .transcribed, language: "en", durationSeconds: 1)))
        try folder.writeTranscript(folder.makeCallTranscript(old, userName: nil, requestedLanguage: nil,
                                                             generatedAt: "2026-11-30T09:30:00+01:00"))
        let bytes = try Data(contentsOf: folder.fileURL("transcript.json"))
        let fake = FakeCallAudio()
        await h.settle(h.transcriber(callAudio: fake))
        #expect(h.calls.isEmpty)
        #expect(fake.openCount == 0)
        let after = try Data(contentsOf: folder.fileURL("transcript.json"))
        #expect(after == bytes)
        let kept = try #require(try folder.readTranscript())
        #expect(!kept.isFromMix)
    }

    // MARK: Failures

    enum Failure: CaseIterable, CustomTestStringConvertible {
        case unreadable, couldNotWrite, missingReader
        var testDescription: String { String(describing: self) }
    }

    private func breakMix(_ failure: Failure, _ h: MacTranscriberHarness) throws -> (any CallAudioReading) {
        switch failure {
        case .unreadable:
            return FakeCallAudio(.fail(names: ["near_me.flac"], onPass: nil))
        case .couldNotWrite:
            try FileManager.default.removeItem(at: h.staging)
            try Data("not a folder".utf8).write(to: h.staging)
            return FakeCallAudio()
        case .missingReader:
            return NoCallAudioReader()
        }
    }

    @Test(arguments: Failure.allCases)
    func mixFailureStatuses(failure: Failure) async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let reader = try breakMix(failure, h)
        await h.settle(h.transcriber(callAudio: reader))
        let expected: TranscriptionProblem
        switch failure {
        case .unreadable: expected = .unreadableAudio
        case .couldNotWrite: expected = .couldNotStage
        case .missingReader: expected = .unexpected
        }
        // Nothing is sent: the mix is built before the request.
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).last == .failed(expected))
        #expect(h.sink.entries.contains { $0.level == .error && $0.message == "building the call mix failed" })
        #expect(!h.exists(folder, "transcript.json"))
    }

    @Test func retryAfterAMixFailureUploads() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let fake = FakeCallAudio(.fail(names: ["near_me.flac"], onPass: nil))
        let transcriber = h.transcriber(callAudio: fake)
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.unreadableAudio))
        #expect(h.calls.isEmpty)
        fake.mode = .bytesAsPCM16
        try h.scriptCallDone()
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.statuses(of: folder).last == .done)
        let doc = try #require(try folder.readTranscript())
        #expect(doc.isFromMix)
    }

    // MARK: Logs and the actor

    @Test func logsCarryNoWordsOrNames() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(userName: "Alex", language: "en")
        let folder = try h.callMeeting(title: "Weekly sync")
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        let messages = h.sink.entries.map(\.message)
        #expect(messages.contains("call labels started") && messages.contains("call labels finished"))
        let fixed: Set<String> = ["call labels started", "call labels finished", "call audio could not be analysed",
                                  "building the call mix failed"]
        let callLines = messages.filter { $0.contains("call") || $0.contains("labels") || $0.contains("mix") }
        #expect(Set(callLines).isSubset(of: fixed))
        let joined = messages.joined(separator: "\n").lowercased()
        for forbidden in ["good", "morning", "everyone", "migration", "friday", "alex", "weekly", "sync",
                          "near_me", "far_remote", "near.wav", folder.name.lowercased()] {
            #expect(!joined.contains(forbidden), "a log line holds \(forbidden)")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func labellingLeavesTheTranscriberFree() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let fake = FakeCallAudio()
        let server = CallScript.Happy()
        h.transport.setHandler { request in
            // The answer is being fetched: the analysis that follows must wait at the gate.
            if request.url.path.hasSuffix("/transcript") { fake.closeGate() }
            return try server.handle(request)
        }
        let transcriber = h.transcriber(callAudio: fake)
        await transcriber.runPass()
        for await _ in fake.blocked { break }
        let rows = await transcriber.items()
        #expect(rows.count == 1)
        #expect(!h.exists(folder, "transcript.json"))
        fake.openGate()
        await transcriber.waitForIdle()
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }
}
