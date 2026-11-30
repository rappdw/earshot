import Foundation
import Testing
import EarshotCore

struct EarmarkErrorReasonTests {
    private func error(_ status: Int, _ detail: String, headers: HTTPHeaders = HTTPHeaders()) -> EarmarkError {
        let escaped = detail.replacingOccurrences(of: "\"", with: "\\\"")
        return EarmarkError(response: .json(status, #"{"detail": "\#(escaped)"}"#, headers: headers))
    }

    @Test(arguments: [
        (401, "missing or invalid token", EarmarkError.Reason.unauthorized),
        (404, "job not found", .notFound),
        (409, "this job has no transcript yet; it is queued", .conflict),
        (410, "this job's files were deleted", .gone),
        (413, "the upload is too large", .tooLarge),
        (415, "the file does not look like audio: send it with an audio content type", .unsupportedMediaType),
        (422, "the uploaded file is empty", .rejected),
        (503, "the job store is unavailable; try again shortly", .unavailable(retryAfter: nil)),
    ])
    func mapsEachStatus(_ status: Int, _ detail: String, _ reason: EarmarkError.Reason) {
        let e = error(status, detail)
        #expect(e.status == status)
        #expect(e.detail == detail)
        #expect(e.reason == reason)
    }

    @Test func reasonsAreDistinct() {
        let all: [EarmarkError.Reason] = [.unauthorized, .notFound, .conflict, .gone, .tooLarge,
                                          .unsupportedMediaType, .rejected, .unavailable(retryAfter: nil),
                                          .noResponse, .unexpectedResponse, .other(status: 500)]
        for i in all.indices {
            for j in all.indices where i != j { #expect(all[i] != all[j]) }
        }
        #expect(EarmarkError.Reason.other(status: 500) != .other(status: 502))
        #expect(EarmarkError.Reason.unavailable(retryAfter: 5) != .unavailable(retryAfter: nil))
    }

    private func retry(_ value: String?, status: Int = 503) -> TimeInterval? {
        var headers = HTTPHeaders()
        if let value { headers["Retry-After"] = value }
        return error(status, "x", headers: headers).retryAfter
    }

    @Test func retryAfterIsRead() {
        #expect(retry("5") == 5)
        #expect(retry("  5 ") == 5)
        #expect(retry("123456789") == 123456789)
        var headers = HTTPHeaders()
        headers["retry-after"] = " 5 "
        #expect(error(503, "x", headers: headers).retryAfter == 5)
        #expect(error(503, "x", headers: headers).reason == .unavailable(retryAfter: 5))
    }

    @Test func retryAfterAbsentOrInvalidIsNil() {
        for bad in [nil, "-1", "1.5", "Fri, 29 Nov 2026 09:00:00 GMT", "abc", "1234567890", "", "  "] as [String?] {
            #expect(retry(bad) == nil, "\(String(describing: bad))")
        }
    }

    @Test func retryAfterOnlyFor503() {
        #expect(retry("5", status: 500) == nil)
        #expect(error(429, "slow down", headers: ["Retry-After": "5"]).reason == .other(status: 429))
    }

    @Test func noResponseReason() {
        let e = EarmarkError(noResponse: URLError(.notConnectedToInternet))
        #expect(e.reason == .noResponse)
        #expect(e.status == nil)
        #expect(e.retryAfter == nil)
        #expect(EarmarkError(status: nil, detail: "x").reason == .noResponse)
    }

    @Test func otherStatuses() {
        for status in [500, 502, 504, 302] {
            #expect(EarmarkError(response: HTTPResponse(status: status)).reason == .other(status: status))
        }
    }

    @Test func existingInitDerivesReason() {
        #expect(EarmarkError(status: 404, detail: "gone").reason == .notFound)
        #expect(EarmarkError(status: 503, detail: "x").reason == .unavailable(retryAfter: nil))
        #expect(EarmarkError(status: 418, detail: "x").reason == .other(status: 418))
        #expect(EarmarkError(status: 200, detail: "x", reason: .unexpectedResponse).reason == .unexpectedResponse)
    }

    @Test func unexpectedResponseHasRouteOnly() {
        let e = EarmarkError.unexpectedResponse(HTTPResponse(status: 200, body: Data("secret body".utf8)),
                                                route: "GET /v1/jobs/{id}")
        #expect(e.status == 200)
        #expect(e.reason == .unexpectedResponse)
        #expect(!e.detail.contains("secret body"))
    }
}
