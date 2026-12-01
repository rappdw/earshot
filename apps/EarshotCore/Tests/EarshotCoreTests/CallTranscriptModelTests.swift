import Foundation
import Testing
import EarshotCore

struct CallTranscriptModelTests {
    private func decode(_ json: String) throws -> EarmarkTranscript {
        try JSONDecoder().decode(EarmarkTranscript.self, from: Data(json.utf8))
    }

    @Test func callExampleDecodes() throws {
        let t = try JSONDecoder().decode(EarmarkTranscript.self, from: ContractExamples.data("call-transcript-json"))
        #expect(t.segments.map(\.channel) == ["near", "far", "far"])
        #expect(t.channels?.near == CallChannelReport(status: .transcribed, reason: nil, language: "en",
                                                      durationSeconds: 8.4, peakDBFS: -6.0))
        #expect(t.channels?.far == CallChannelReport(status: .transcribed, reason: nil, language: "en",
                                                     durationSeconds: 12.0, peakDBFS: -12.0))
        #expect(t.channels?[.near]?.durationSeconds == 8.4)
        #expect(t.harmonize == HarmonizeReport(enabled: true, dropped: 1))
    }

    @Test func callJobExampleIsKindCall() throws {
        let job = try JSONDecoder().decode(EarmarkJob.self, from: ContractExamples.data("call-job-done"))
        #expect(job.kind == .call)
        #expect(job.status == .done)
        #expect(job.durationSeconds == 12.0)
        #expect(JobKind(rawValue: "call").rawValue == "call")
    }

    @Test func transcriptionExampleHasNoCallFields() throws {
        let t = try JSONDecoder().decode(EarmarkTranscript.self, from: ContractExamples.data("transcript-json"))
        #expect(t.segments.allSatisfy { $0.channel == nil })
        #expect(t.channels == nil)
        #expect(t.harmonize == nil)
    }

    @Test func skippedChannelDecodes() throws {
        let t = try decode("""
        {"segments": [], "channels": {
          "near": {"status": "transcribed", "reason": null, "language": "en", "duration_s": 1.0, "peak_dbfs": -6.0},
          "far": {"status": "skipped", "reason": "silent (no signal)", "language": null, "duration_s": null, "peak_dbfs": null}}}
        """)
        #expect(t.channels?.far == CallChannelReport(status: .skipped, reason: "silent (no signal)"))
    }

    @Test func unknownStatusAndFieldsDecode() throws {
        let t = try decode("""
        {"segments": [{"start": 0, "end": 1, "text": "x", "channel": "near", "extra": 1}],
         "channels": {"near": {"status": "partial", "surprise": true}, "other": {"status": "x"}},
         "harmonize": {"enabled": false, "dropped": 0, "more": 1}, "future": []}
        """)
        #expect(t.channels?.near?.status == .unknown("partial"))
        #expect(t.channels?.far == nil)
        #expect(t.harmonize == HarmonizeReport(enabled: false, dropped: 0))
    }

    @Test func wrongTypeFailsTheDecode() {
        #expect(throws: (any Error).self) {
            try decode(#"{"segments": [], "harmonize": {"enabled": "yes"}}"#)
        }
    }

    @Test func callTranscriptNeedsChannels() async throws {
        let transport = FakeTransport()
        transport.enqueue(.json(200, try ContractExamples.text("transcript-json")))
        let error = await TestEnv.thrown { try await TestEnv.client(transport).callTranscript(TestEnv.jobID) }
        #expect((error as? EarmarkError)?.reason == .unexpectedResponse)
    }

    @Test func callTranscriptReturnsTheCall() async throws {
        let transport = FakeTransport()
        transport.enqueue(try CallScript.transcript())
        let t = try await TestEnv.client(transport).callTranscript(TestEnv.jobID)
        #expect(t.channels != nil)
        #expect(t.jobID == TestEnv.jobID)
    }
}
