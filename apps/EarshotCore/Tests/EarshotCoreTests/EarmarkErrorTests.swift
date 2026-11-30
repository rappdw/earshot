import Foundation
import Testing
import EarshotCore

struct EarmarkErrorTests {
    private func response(_ status: Int, _ body: String) -> HTTPResponse {
        .json(status, body)
    }

    @Test func parsesDetailFromContractErrorBody() {
        let e = EarmarkError(response: response(404, #"{"detail": "job not found"}"#))
        #expect(e.status == 404)
        #expect(e.detail == "job not found")
    }

    @Test func parsesContractExampleError() {
        let e = EarmarkError(response: response(409, #"{ "detail": "this job has no transcript yet; it is queued" }"#))
        #expect(e.status == 409)
        #expect(e.detail == "this job has no transcript yet; it is queued")
    }

    @Test func ignoresOtherFieldsInErrorBody() {
        let e = EarmarkError(response: response(400, #"{"error": "no", "detail": "bad", "x": 1}"#))
        #expect(e.detail == "bad")
        let onlyError = EarmarkError(response: response(400, #"{"error": "no"}"#))
        #expect(onlyError.detail == #"{"error": "no"}"#)
    }

    @Test func keepsDetailVerbatim() {
        let e = EarmarkError(response: response(400, #"{"detail": "  <script>x</script> "}"#))
        #expect(e.detail == "  <script>x</script> ")
    }

    @Test func cutsLongDetail() {
        let long = String(repeating: "a", count: 600)
        let e = EarmarkError(response: response(400, #"{"detail": "\#(long)"}"#))
        #expect(e.detail == String(repeating: "a", count: 500))
    }

    @Test func nonJSONBodyBecomesTrimmedPrefix() {
        let html = "\n  <html>" + String(repeating: "b", count: 400) + "</html>\n"
        let e = EarmarkError(response: HTTPResponse(status: 502, body: Data(html.utf8)))
        #expect(e.status == 502)
        #expect(e.detail.count == 200)
        #expect(e.detail.hasPrefix("<html>bbb"))
    }

    @Test func nonStringDetailFallsBackToBody() {
        let e = EarmarkError(response: response(422, #"{"detail": [{"msg": "bad"}]}"#))
        #expect(e.detail == #"{"detail": [{"msg": "bad"}]}"#)
        let arr = EarmarkError(response: response(500, "[1, 2]"))
        #expect(arr.detail == "[1, 2]")
    }

    @Test func invalidUTF8IsReplaced() {
        let e = EarmarkError(response: HTTPResponse(status: 500, body: Data([0x61, 0xFF, 0x62])))
        #expect(e.detail == "a\u{FFFD}b")
    }

    @Test func emptyBodyGivesEmptyDetail() {
        let e = EarmarkError(response: HTTPResponse(status: 502))
        #expect(e.status == 502)
        #expect(e.detail == "")
    }

    @Test func noResponseHasNilStatus() {
        struct Down: Error, LocalizedError { var errorDescription: String? { "connection refused" } }
        let e = EarmarkError(noResponse: Down())
        #expect(e.status == nil)
        #expect(e.detail == "connection refused")
        let long = EarmarkError(noResponse: NSError(domain: String(repeating: "d", count: 700), code: 1))
        #expect(long.detail.count == 500)
    }

    @Test func descriptionFormats() {
        #expect(EarmarkError(status: 404, detail: "job not found").description == "HTTP 404: job not found")
        #expect(EarmarkError(status: 502, detail: "").description == "HTTP 502")
        #expect(EarmarkError(status: nil, detail: "timed out").description == "no response from earmark: timed out")
        #expect(EarmarkError(status: nil, detail: "").description == "no response from earmark")
    }

    @Test func equality() {
        #expect(EarmarkError(status: 1, detail: "a") == EarmarkError(status: 1, detail: "a"))
        #expect(EarmarkError(status: 1, detail: "a") != EarmarkError(status: 2, detail: "a"))
        #expect(EarmarkError(status: nil, detail: "a") != EarmarkError(status: 1, detail: "a"))
        #expect(EarmarkError(status: 1, detail: "a") != EarmarkError(status: 1, detail: "b"))
    }
}
