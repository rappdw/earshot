import Foundation
import EarshotCore

/// Builders for earmark's answers to a call.
enum CallScript {
    static let exampleJobID = JobID("5c8d2b7a1e3f4a6b9c0d2e4f6a8b1c3d")!

    /// 200; nil omits api_version.
    static func whoami(_ version: String?, label: String = "alex") -> HTTPResponse {
        var object: [String: Any] = ["label": label]
        if let version { object["api_version"] = version }
        return .json(200, JobScript.body(object))
    }

    /// 200 with the body as given.
    static func whoamiRaw(_ body: String) -> HTTPResponse { .json(200, body) }

    static func job(_ id: JobID = TestEnv.jobID, _ status: String, error: String? = nil) -> HTTPResponse {
        JobScript.job(id, status, kind: "call", error: error)
    }

    /// The same, for TestEnv.jobID.
    static func job(_ status: String, error: String? = nil) -> HTTPResponse {
        job(TestEnv.jobID, status, error: error)
    }

    /// 200, the contract's call-transcript-json example with job_id replaced by id.
    static func transcript(_ id: JobID = TestEnv.jobID) throws -> HTTPResponse {
        let text = try ContractExamples.text("call-transcript-json")
            .replacingOccurrences(of: exampleJobID.rawValue, with: id.rawValue)
        return .json(200, text)
    }

    /// An earmark that answers whoami 1.3, accepts POST /v1/calls, polls
    /// queued, running, done, serves the example transcript, and deletes.
    /// killAtRequest makes that request (0-based) throw CancellationError once.
    final class Happy: @unchecked Sendable {
        private let lock = NSLock()
        private var requestCount = 0
        private var polls = 0
        private var kill: Int?

        init(killAtRequest: Int? = nil) { kill = killAtRequest }

        func handle(_ request: HTTPRequest) throws -> HTTPResponse {
            enum Step { case kill, answer(Int) }
            let step: Step = lock.withLock {
                let n = requestCount
                requestCount += 1
                if kill == n { kill = nil; return .kill }
                if request.method == .get, request.url.path.hasPrefix("/v1/jobs/"),
                   !request.url.path.hasSuffix("/transcript") {
                    polls += 1
                    return .answer(polls)
                }
                return .answer(0)
            }
            switch step {
            case .kill: throw CancellationError()
            case .answer(let poll):
                let path = request.url.path
                switch request.method {
                case .post: return JobScript.accepted()
                case .delete: return JobScript.deleted()
                default:
                    if path == "/v1/whoami" { return whoami("1.3") }
                    if path.hasSuffix("/transcript") { return try transcript() }
                    return job(TestEnv.jobID, poll == 1 ? "queued" : poll == 2 ? "running" : "done")
                }
            }
        }
    }
}
