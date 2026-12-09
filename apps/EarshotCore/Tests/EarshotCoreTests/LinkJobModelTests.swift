import Foundation
import Testing
import EarshotCore

struct LinkJobModelTests {
    private func decode(_ name: String) throws -> EarmarkJob {
        try JSONDecoder().decode(EarmarkJob.self, from: try ContractExamples.data(name))
    }

    @Test func linkExamplesDecode() throws {
        let queued = try decode("link-job-queued")
        #expect(queued.status == .queued)
        #expect(queued.source == "youtube")
        #expect(queued.title == nil)

        let done = try decode("link-job-done")
        #expect(done.status == .done)
        #expect(done.source == "youtube")
        #expect(done.title == "The roadmap, explained")
        #expect(done.durationSeconds == 9.8)
        #expect(done.error == nil)

        let failed = try decode("link-job-failed")
        #expect(failed.status == .failed)
        #expect(failed.source == "url")
        #expect(failed.error == "The audio is larger than this server's limit (EARMARK_MAX_AUDIO_MB).")
    }

    @Test func uploadExamplesHaveNilSourceAndTitle() throws {
        for name in ["job-queued", "job-done"] {
            let job = try decode(name)
            #expect(job.source == nil && job.title == nil, Comment(rawValue: name))
        }
    }

    @Test func acceptedLinkExampleDecodes() throws {
        let accepted = try JSONDecoder().decode(AcceptedJob.self, from: try ContractExamples.data("link-accepted"))
        #expect(accepted.jobID == LinkServer.jobID)
        #expect(accepted.status == .queued)
    }

    @Test func titleOfWrongTypeIsNil() throws {
        let cases = [#"{"job_id":"abc","status":"done","title":5,"source":["x"]}"#,
                     #"{"job_id":"abc","status":"done","title":null,"source":null}"#,
                     #"{"job_id":"abc","status":"done","title":{"a":1},"source":true}"#,
                     #"{"job_id":"abc","status":"done"}"#]
        for text in cases {
            let job = try JSONDecoder().decode(EarmarkJob.self, from: Data(text.utf8))
            #expect(job.title == nil && job.source == nil, Comment(rawValue: text))
            #expect(job.status == .done)
        }
    }

    @Test func titleIsKeptRaw() throws {
        let text = #"{"job_id":"abc","status":"done","title":"  <b>Hi</b>‮\n "}"#
        let job = try JSONDecoder().decode(EarmarkJob.self, from: Data(text.utf8))
        #expect(job.title == "  <b>Hi</b>\u{202E}\n ")
    }
}
