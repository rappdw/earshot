import Foundation
import Testing
import EarshotCore

struct CallMixRequestKeyTests {
    private let near = AudioIdentity(fileName: "near_me.flac", size: 2048, modifiedSeconds: 1_795_856_400)
    private let far = AudioIdentity(fileName: "far_remote.flac", size: 4096, modifiedSeconds: 1_795_856_401)

    private func key(near: AudioIdentity? = nil, far: AudioIdentity? = nil, prompt: String? = nil,
                     language: String? = nil) -> String {
        RequestKey.callMix(near: near ?? self.near, far: far ?? self.far, prompt: prompt, language: language)
    }

    @Test func pinnedKeys() {
        #expect(key(prompt: "Kong Kafka", language: "en") == "08a913f73ba84b3f")
        let a = AudioIdentity(fileName: "near_me.wav", size: 1, modifiedSeconds: 0)
        let b = AudioIdentity(fileName: "far_remote.wav", size: 2, modifiedSeconds: -1)
        #expect(key(near: a, far: b) == "fc9790badea5c91e")
    }

    @Test func differsFromCallKeys() {
        let old = RequestKey.call(near: near, far: far, prompt: "Kong Kafka", language: "en", harmonize: false)
        #expect(old == "b1dc9a9d44fc0dc0")
        let new = key(prompt: "Kong Kafka", language: "en")
        #expect(new != old)
        #expect(new != RequestKey.call(near: near, far: far, prompt: "Kong Kafka", language: "en", harmonize: true))
    }

    @Test func everyInputChangesKey() {
        let base = key()
        func renamed(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: "x.flac", size: i.size, modifiedSeconds: i.modifiedSeconds) }
        func resized(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: i.fileName, size: i.size + 1, modifiedSeconds: i.modifiedSeconds) }
        func touched(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: i.fileName, size: i.size, modifiedSeconds: i.modifiedSeconds + 1) }
        let others = [
            key(near: renamed(near)), key(near: resized(near)), key(near: touched(near)),
            key(far: renamed(far)), key(far: resized(far)), key(far: touched(far)),
            key(near: far, far: near), key(prompt: "x"), key(language: "en"),
        ]
        #expect(Set(others + [base]).count == others.count + 1)
    }

    private func files(near nearBytes: Int = 2048, far farBytes: Int = 4096) throws -> (dir: URL, near: URL, far: URL) {
        let dir = try RepoFiles.temporaryDirectory()
        let near = dir.appendingPathComponent("near_me.flac"), far = dir.appendingPathComponent("far_remote.flac")
        try Data(repeating: 1, count: nearBytes).write(to: near)
        try Data(repeating: 2, count: farBytes).write(to: far)
        let date = Date(timeIntervalSince1970: 1_795_856_400.9)
        for url in [near, far] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        return (dir, near, far)
    }

    private func job(_ f: (dir: URL, near: URL, far: URL), options: CallOptions = CallOptions()) -> MixCallJob {
        MixCallJob(near: f.near, far: f.far, options: options, stagingDirectory: f.dir, reader: FakeCallAudio())
    }

    @Test func stableForSameFiles() throws {
        let f = try files(); defer { try? FileManager.default.removeItem(at: f.dir) }
        let first = try job(f).requestKey()
        #expect(try job(f).requestKey() == first)
        // The key does not depend on the staging folder, the reader or the converter.
        let other = MixCallJob(near: f.near, far: f.far, stagingDirectory: URL(fileURLWithPath: "/elsewhere"),
                               reader: NoCallAudioReader(), converter: FakeUploadConverter())
        #expect(try other.requestKey() == first)
        // Whole-second mtime, as request_key reads it.
        #expect(first == key(near: AudioIdentity(fileName: "near_me.flac", size: 2048, modifiedSeconds: 1_795_856_400),
                             far: AudioIdentity(fileName: "far_remote.flac", size: 4096, modifiedSeconds: 1_795_856_400),
                             prompt: nil, language: nil))
        // Changing either file changes it.
        try Data(repeating: 1, count: 2049).write(to: f.near)
        #expect(try job(f).requestKey() != first)
    }

    @Test func jobKeyUsesTrimmedPromptAndLanguage() throws {
        let f = try files(); defer { try? FileManager.default.removeItem(at: f.dir) }
        let plain = try job(f, options: CallOptions(initialPrompt: "Kong Kafka", language: "en")).requestKey()
        let spaced = try job(f, options: CallOptions(initialPrompt: "  Kong Kafka \n", language: "EN")).requestKey()
        #expect(plain == spaced)
        let near = try AudioIdentity(of: f.near), far = try AudioIdentity(of: f.far)
        #expect(plain == key(near: near, far: far, prompt: "Kong Kafka", language: "en"))
        #expect(try job(f, options: CallOptions(initialPrompt: "   ")).requestKey() == (try job(f).requestKey()))
        // harmonize is always false, whatever was asked for.
        #expect(job(f, options: CallOptions(harmonize: true)).options.harmonize == false)
        #expect(job(f).options.harmonize == false)
    }

    @Test func jobKeyRefusals() throws {
        let f = try files(); defer { try? FileManager.default.removeItem(at: f.dir) }
        #expect(throws: EarmarkRequestError.unknownLanguage("xx")) {
            try job(f, options: CallOptions(language: "xx")).requestKey()
        }
        let missingNear = MixCallJob(near: f.dir.appendingPathComponent("none.flac"), far: f.far,
                                     stagingDirectory: f.dir, reader: FakeCallAudio())
        #expect(throws: EarmarkRequestError.fileMissing(field: "near")) { try missingNear.requestKey() }
        let missingFar = MixCallJob(near: f.near, far: f.dir.appendingPathComponent("none.flac"),
                                    stagingDirectory: f.dir, reader: FakeCallAudio())
        #expect(throws: EarmarkRequestError.fileMissing(field: "far")) { try missingFar.requestKey() }
        let e = try files(near: 0); defer { try? FileManager.default.removeItem(at: e.dir) }
        #expect(throws: EarmarkRequestError.fileEmpty(field: "near")) { try job(e).requestKey() }
        let g = try files(far: 0); defer { try? FileManager.default.removeItem(at: g.dir) }
        #expect(throws: EarmarkRequestError.fileEmpty(field: "far")) { try job(g).requestKey() }
    }
}
