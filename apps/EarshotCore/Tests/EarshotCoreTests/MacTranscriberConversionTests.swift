import Foundation
import Testing
import EarshotCore

struct MacTranscriberConversionTests {
    private let id = TestEnv.jobID

    private func take(_ h: MacTranscriberHarness, _ transcriber: MacTranscriber, _ folder: MeetingFolder) async {
        await transcriber.transcribe(id: h.id(folder))
        await transcriber.waitForIdle()
    }

    private func convertFolders(_ h: MacTranscriberHarness) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: h.staging.path)) ?? [])
            .filter { $0.hasPrefix(UploadConversion.folderPrefix) }
    }

    /// Records the convert folders (and their files) that exist when a POST arrives.
    private final class PostWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [[String]] = []
        func add(_ value: [String]) { lock.withLock { seen.append(value) } }
        var all: [[String]] { lock.withLock { seen } }
    }

    // MARK: The original is never touched

    @Test func originalBytesAndMtimeUnchanged() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let bytes = try h.snapshot(folder)
        let times = try h.mtimes(folder)
        let oldNames = h.listing(folder)
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        #expect(h.exists(folder, "transcript.json"))
        for name in oldNames {
            #expect(try Data(contentsOf: folder.fileURL(name)) == bytes[name])
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.fileURL(name).path)
            #expect(attributes[.modificationDate] as? Date == times[name])
        }
        #expect(h.listing(folder) == (oldNames + ["transcript.json", "transcript.md"]).sorted())
    }

    @Test func uploadedFileIsTheConvertedOne() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.scriptSingleDone()
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        let file = try #require(try h.parts(ofRequestAt: 0).first { $0.name == "file" })
        #expect(file.body == Data("fLaC-converted:far_remote.wav".utf8))
        let original = try h.snapshot(folder)["far_remote.wav"]
        #expect(file.body != original)
    }

    // MARK: The convert folder

    @Test func convertFolderGoneAfterUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let watch = PostWatch()
        let staging = h.staging
        h.transport.setHandler { request in
            if request.method == .post {
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [])
                    .filter { $0.hasPrefix(UploadConversion.folderPrefix) }
                var files: [String] = []
                for name in names {
                    let inner = (try? FileManager.default.contentsOfDirectory(
                        atPath: staging.appendingPathComponent(name).path)) ?? []
                    files += inner
                }
                watch.add(files)
                return JobScript.accepted()
            }
            if request.url.path.hasSuffix("/transcript") { return JobScript.transcript() }
            if request.method == .delete { return JobScript.deleted() }
            return JobScript.job("done")
        }
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        // During the POST the folder held the converted file; afterwards nothing is left.
        #expect(watch.all == [["far.flac"]])
        #expect(convertFolders(h).isEmpty)
    }

    @Test func convertFolderGoneAfterACallUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        let watch = PostWatch()
        let staging = h.staging
        h.transport.setHandler { request in
            switch (request.method, request.url.path) {
            case (.get, "/v1/whoami"): return CallScript.whoami("1.3")
            case (.post, _):
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [])
                    .filter { $0.hasPrefix(UploadConversion.folderPrefix) }
                var files: [String] = []
                for name in names {
                    files += (try? FileManager.default.contentsOfDirectory(
                        atPath: staging.appendingPathComponent(name).path)) ?? []
                }
                watch.add(files.sorted())
                return JobScript.error(413, "too large")
            default: return JobScript.deleted()
            }
        }
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        #expect(watch.all == [["far.flac", "near.flac"]])
        #expect(convertFolders(h).isEmpty)
    }

    @Test func callRequestKeyReadsTheOriginals() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(failure: CancellationError())
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        let saved = try #require(h.callState(folder))
        let expected = try h.callKey(folder)
        #expect(saved.key == expected)
        #expect(saved.phase == .waiting)
    }

    @Test func convertFolderGoneAfterFailedUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        h.transport.enqueue(JobScript.error(413, "too large"))
        await take(h, h.transcriber(converter: FakeUploadConverter()), folder)
        #expect(h.calls == ["POST /v1/transcriptions"])
        #expect(convertFolders(h).isEmpty)
        let status = try #require(h.statuses(of: folder).last)
        #expect(status.canRetry)
    }

    @Test func leftoverConvertFolderSweptAtIdlePass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let fm = FileManager.default
        let left = h.staging.appendingPathComponent("convert-LEFT", isDirectory: true)
        try fm.createDirectory(at: left, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: left.appendingPathComponent("far.flac"))
        let other = h.staging.appendingPathComponent("keep-me", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        await h.settle(h.transcriber(converter: FakeUploadConverter()))
        #expect(!fm.fileExists(atPath: left.path))
        #expect(fm.fileExists(atPath: other.path))
    }

    // MARK: Failures

    @Test func conversionFailureShowsUnreadableAudio() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let transcriber = h.transcriber(converter: FakeUploadConverter(.fail(.unreadableSource)))
        await take(h, transcriber, folder)
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).last == .failed(.unreadableAudio))
        // The saved state stays submitting, so Retry or a relaunch tries again.
        #expect(h.farState(folder)?.phase == .submitting)
        #expect(h.farState(folder)?.failure == nil)
        #expect(convertFolders(h).isEmpty)
    }

    @Test func writeFailureShowsCouldNotStage() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        await take(h, h.transcriber(converter: FakeUploadConverter(.fail(.couldNotWrite))), folder)
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).last == .failed(.couldNotStage))
    }

    @Test func lengthMismatchShowsUnreadableAudio() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let report = UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 48_000, outputFrames: 100)
        await take(h, h.transcriber(converter: FakeUploadConverter(.report(report))), folder)
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).last == .failed(.unreadableAudio))
        #expect(convertFolders(h).isEmpty)
    }

    @Test func missingConverterShowsUnexpected() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        await take(h, h.transcriber(), folder)
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).last == .failed(.unexpected))
    }

    @Test func retryAfterAConversionFailureUploads() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavInPerson()
        let converter = FakeUploadConverter(.fail(.unreadableSource))
        let transcriber = h.transcriber(converter: converter)
        await take(h, transcriber, folder)
        #expect(h.statuses(of: folder).last == .failed(.unreadableAudio))
        converter.mode = .convert
        h.scriptSingleDone()
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func oldServerConvertsNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        h.transport.enqueue(CallScript.whoami("1.1"))
        let converter = FakeUploadConverter()
        await take(h, h.transcriber(converter: converter), folder)
        #expect(h.calls == ["GET /v1/whoami"])
        #expect(converter.calls.isEmpty)
        #expect(convertFolders(h).isEmpty)
        let version = EarmarkAPIVersion(major: 1, minor: 1)
        #expect(h.statuses(of: folder).last == .failed(.callsUnsupported(serverVersion: version)))
    }
}
