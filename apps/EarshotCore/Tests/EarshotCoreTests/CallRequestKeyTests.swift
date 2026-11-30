import Foundation
import Testing
import EarshotCore

struct CallRequestKeyTests {
    private let near = AudioIdentity(fileName: "near_me.flac", size: 2048, modifiedSeconds: 1_795_856_400)
    private let far = AudioIdentity(fileName: "far_remote.flac", size: 4096, modifiedSeconds: 1_795_856_400)

    private func key(near: AudioIdentity? = nil, far: AudioIdentity? = nil, prompt: String? = nil,
                     language: String? = nil, harmonize: Bool = true) -> String {
        RequestKey.call(near: near ?? self.near, far: far ?? self.far, prompt: prompt,
                        language: language, harmonize: harmonize)
    }

    @Test func pinnedKeys() {
        #expect(key(prompt: "Kubernetes, Alex", language: "en") == "32268771d13c568f")
        #expect(key() == "56e7ca110c1ede03")
        #expect(key(harmonize: false) == "1a41515fba50112e")
    }

    @Test func everyInputChangesKey() {
        let base = key()
        func renamed(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: "x.flac", size: i.size, modifiedSeconds: i.modifiedSeconds) }
        func resized(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: i.fileName, size: i.size + 1, modifiedSeconds: i.modifiedSeconds) }
        func touched(_ i: AudioIdentity) -> AudioIdentity { AudioIdentity(fileName: i.fileName, size: i.size, modifiedSeconds: i.modifiedSeconds + 1) }
        let others = [
            key(near: renamed(near)), key(near: resized(near)), key(near: touched(near)),
            key(far: renamed(far)), key(far: resized(far)), key(far: touched(far)),
            key(near: far, far: near),
            key(prompt: "x"), key(language: "en"), key(harmonize: false),
        ]
        #expect(Set(others + [base]).count == others.count + 1)
    }

    @Test func harmonizeNilEqualsTrue() throws {
        let h = try CallHarness(); defer { h.cleanup() }
        #expect(h.key(CallOptions(harmonize: nil)) == h.key(CallOptions(harmonize: true)))
        #expect(h.key(CallOptions(harmonize: false)) != h.key(CallOptions(harmonize: true)))
    }

    @Test func jobKeyUsesTrimmedPromptAndLanguage() throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let identityNear = try AudioIdentity(of: h.near)
        let identityFar = try AudioIdentity(of: h.far)
        #expect(identityNear == near)
        #expect(identityFar == far)
        let options = CallOptions(initialPrompt: "  Kubernetes, Alex ", language: "EN")
        #expect(h.key(options) == RequestKey.call(near: identityNear, far: identityFar,
                                                  prompt: "Kubernetes, Alex", language: "en", harmonize: true))
        #expect(h.key(options) == "32268771d13c568f")
    }

    @Test func jobKeyRefusals() throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let missing = h.dir.appendingPathComponent("nothing.flac")
        let empty = try TestEnv.writeAudio(Data(), named: "empty.flac", in: h.dir)
        func refusal(_ job: CallJob) -> EarmarkRequestError? {
            do { _ = try job.requestKey(); return nil } catch { return error as? EarmarkRequestError }
        }
        #expect(refusal(CallJob(near: missing, far: h.far, stagingDirectory: h.staging)) == .fileMissing(field: "near"))
        #expect(refusal(CallJob(near: h.near, far: missing, stagingDirectory: h.staging)) == .fileMissing(field: "far"))
        #expect(refusal(CallJob(near: empty, far: h.far, stagingDirectory: h.staging)) == .fileEmpty(field: "near"))
        #expect(refusal(CallJob(near: h.near, far: empty, stagingDirectory: h.staging)) == .fileEmpty(field: "far"))
        #expect(refusal(h.job(CallOptions(language: "xx"))) == .unknownLanguage("xx"))
        #expect(h.store.saves.isEmpty)
        #expect(h.store.current == nil)
    }

    @Test func jobKeyRefusalStopsRunnerBeforeAnything() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let job = CallJob(near: h.dir.appendingPathComponent("nothing.flac"), far: h.far, stagingDirectory: h.staging)
        let runner = JobRunner(spec: job, client: h.client, clock: h.clock, store: h.store, policy: JobRunnerPolicy())
        let error = await TestEnv.thrown { try await runner.run() }
        #expect(error as? EarmarkRequestError == .fileMissing(field: "near"))
        #expect(h.store.saves.isEmpty)
        #expect(h.transport.requests.isEmpty)
    }
}
