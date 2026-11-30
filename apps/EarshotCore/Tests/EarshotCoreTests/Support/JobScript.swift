import Foundation
import EarshotCore

/// Builders for earmark's answers.
enum JobScript {
    static let otherID = JobID("8d2e6b0c4a9f4e1d8c7b6a5f4e3d2c1b")!

    static func body(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func accepted(_ id: JobID = TestEnv.jobID, status: String = "queued") -> HTTPResponse {
        .json(202, body(["job_id": id.rawValue, "status": status]))
    }

    static func job(_ id: JobID = TestEnv.jobID, _ status: String, kind: String = "transcription",
                    stage: String? = nil, error: String? = nil) -> HTTPResponse {
        var object: [String: Any] = ["job_id": id.rawValue, "status": status, "kind": kind]
        if let stage { object["stage"] = stage }
        if let error { object["error"] = error }
        return .json(200, body(object))
    }

    /// The same, for TestEnv.jobID.
    static func job(_ status: String, kind: String = "transcription",
                    stage: String? = nil, error: String? = nil) -> HTTPResponse {
        job(TestEnv.jobID, status, kind: kind, stage: stage, error: error)
    }

    static func transcript(_ id: JobID = TestEnv.jobID, texts: [String] = ["hello"]) -> HTTPResponse {
        let segments = texts.enumerated().map { ["start": Double($0.offset), "end": Double($0.offset) + 1, "text": $0.element] as [String: Any] }
        return .json(200, body(["job_id": id.rawValue, "segments": segments, "warnings": [String]()]))
    }

    static func summary(_ id: JobID = TestEnv.jobID, text: String) -> HTTPResponse {
        .json(200, body(["job_id": id.rawValue, "text": text]))
    }

    static func deleted(_ id: JobID = TestEnv.jobID) -> HTTPResponse {
        .json(200, body(["job_id": id.rawValue, "status": "done", "purged_at": "2026-11-28T09:30:00Z"]))
    }

    static func error(_ status: Int, _ detail: String, retryAfter: String? = nil) -> HTTPResponse {
        var headers = HTTPHeaders()
        if let retryAfter { headers["Retry-After"] = retryAfter }
        return .json(status, body(["detail": detail]), headers: headers)
    }

    /// A proxy's HTML error page.
    static func html(_ status: Int) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "text/html"],
                     body: Data("<html><body>gateway</body></html>".utf8))
    }

    /// An earmark that always works: POST accepts, polls say queued, running,
    /// then done, the result and the DELETE succeed. `killAtRequest` makes
    /// that request (0-based, counting every request) throw CancellationError once.
    final class Happy: @unchecked Sendable {
        private let lock = NSLock()
        private var requestCount = 0
        private var polls = 0
        private var kill: Int?
        private let kind: String

        init(kind: String = "transcription", killAtRequest: Int? = nil) {
            self.kind = kind
            self.kill = killAtRequest
        }

        func handle(_ request: HTTPRequest) throws -> HTTPResponse {
            enum Step { case kill, answer(Int) }
            let step: Step = lock.withLock {
                let n = requestCount
                requestCount += 1
                if kill == n { kill = nil; return .kill }
                if request.method == .get, !request.url.path.hasSuffix("/transcript"),
                   !request.url.path.hasSuffix("/summary") {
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
                    if path.hasSuffix("/transcript") { return JobScript.transcript() }
                    if path.hasSuffix("/summary") { return JobScript.summary(text: "## Notes\n") }
                    return JobScript.job(TestEnv.jobID, poll == 1 ? "queued" : poll == 2 ? "running" : "done", kind: kind)
                }
            }
        }
    }
}
