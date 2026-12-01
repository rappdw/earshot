import Foundation
import Testing
import EarshotCore

struct TokenHolderTests {
    private func lookUp(_ transport: FakeTransport) async throws -> TokenHolderStatus {
        try await TokenHolder.lookUp(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport)
    }

    private func status(whoami response: HTTPResponse) async throws -> TokenHolderStatus {
        let transport = FakeTransport()
        transport.enqueue(response)
        return try await lookUp(transport)
    }

    private func status(label: String) async throws -> TokenHolderStatus {
        try await status(whoami: .json(200, JobScript.body(["label": label, "api_version": "1.3"])))
    }

    // MARK: Labels

    @Test func namedLabelIsShownVerbatim() async throws {
        let result = try await status(label: "alex-phone")
        #expect(result == .named("alex-phone"))
        #expect(result.text == "The stored token belongs to alex-phone.")
    }

    @Test func operatorLabelIsShownAsIs() async throws {
        let result = try await status(label: "operator")
        #expect(result.text == "The stored token belongs to operator.")
    }

    @Test func labelIsTrimmed() async throws {
        let result = try await status(label: "  alex-mac \n")
        #expect(result == .named("alex-mac"))
    }

    @Test func blankLabelIsUnnamed() async throws {
        let result = try await status(label: "  \n ")
        #expect(result == .unnamed)
        let empty = try await status(label: "")
        #expect(empty == .unnamed)
    }

    @Test func missingLabelIsUnnamed() async throws {
        let result = try await status(whoami: .json(200, #"{"api_version":"1.3"}"#))
        #expect(result == .unnamed)
    }

    @Test func nonStringLabelIsUnnamed() async throws {
        let result = try await status(whoami: .json(200, #"{"label": 7}"#))
        #expect(result == .unnamed)
    }

    @Test func controlCharacterLabelIsNotShown() async throws {
        let result = try await status(label: "al\u{0007}ex")
        #expect(result == .unnamed)
    }

    @Test func bidiOverrideLabelIsNotShown() async throws {
        let result = try await status(label: "alex\u{202E}enohp")
        #expect(result == .unnamed)
    }

    @Test func lineSeparatorLabelIsNotShown() async throws {
        let result = try await status(label: "alex\u{2028}phone")
        #expect(result == .unnamed)
    }

    @Test func paragraphSeparatorLabelIsNotShown() async throws {
        let result = try await status(label: "alex\u{2029}phone")
        #expect(result == .unnamed)
    }

    @Test func innerNewlineLabelIsNotShown() async throws {
        let result = try await status(label: "alex\nphone")
        #expect(result == .unnamed)
    }

    @Test func privateUseLabelIsNotShown() async throws {
        let result = try await status(label: "alex\u{E000}")
        #expect(result == .unnamed)
    }

    @Test func unassignedScalarLabelIsNotShown() async throws {
        let result = try await status(label: "alex\u{0378}")
        #expect(result == .unnamed)
    }

    @Test func overlongLabelIsNotShown() async throws {
        let result = try await status(label: String(repeating: "a", count: 65))
        #expect(result == .unnamed)
    }

    @Test func longestLabelIsShown() async throws {
        let label = String(repeating: "a", count: 64)
        let result = try await status(label: label)
        #expect(result == .named(label))
    }

    @Test func countsScalarsNotBytes() {
        let wide = String(repeating: "\u{00FC}", count: 64)
        #expect(TokenHolder.displayLabel(wide) == wide)
        #expect(TokenHolder.displayLabel(wide + "\u{00FC}") == nil)
    }

    @Test func plainUnicodeLabelIsShown() {
        #expect(TokenHolder.displayLabel("\u{00DC}n\u{00EF}") == "\u{00DC}n\u{00EF}")
        #expect(TokenHolder.displayLabel("a b") == "a b")
        #expect(TokenHolder.displayLabel(nil) == nil)
    }

    // MARK: Errors

    @Test func whoami404IsNotReported() async throws {
        let result = try await status(whoami: JobScript.error(404, "not found"))
        #expect(result == .notReported)
    }

    @Test func whoami401IsRejected() async throws {
        let result = try await status(whoami: JobScript.error(401, "missing or invalid API token"))
        #expect(result == .rejected)
    }

    @Test func noResponseIsUnreachable() async throws {
        let transport = FakeTransport()
        transport.enqueue(failure: URLError(.notConnectedToInternet))
        let result = try await lookUp(transport)
        #expect(result == .unreachable)
    }

    @Test func status503IsUnreachable() async throws {
        let result = try await status(whoami: JobScript.error(503, "busy"))
        #expect(result == .unreachable)
    }

    @Test func status500IsUnreachable() async throws {
        let result = try await status(whoami: JobScript.error(500, "broken"))
        #expect(result == .unreachable)
        let bad = try await status(whoami: JobScript.error(502, "gateway"))
        #expect(bad == .unreachable)
        let timeout = try await status(whoami: JobScript.error(504, "timeout"))
        #expect(timeout == .unreachable)
        let last = try await status(whoami: JobScript.error(599, "odd"))
        #expect(last == .unreachable)
    }

    @Test func unreadableBodyIsUnnamed() async throws {
        let result = try await status(whoami: .json(200, "[]"))
        #expect(result == .unnamed)
    }

    @Test func otherStatusIsUnnamed() async throws {
        let result = try await status(whoami: JobScript.error(403, "forbidden"))
        #expect(result == .unnamed)
    }

    @Test func nonEarmarkErrorIsUnreachable() {
        #expect(TokenHolder.status(for: URLError(.timedOut)) == .unreachable)
    }

    @Test func cancellationHasNoStatus() {
        #expect(TokenHolder.status(for: CancellationError()) == nil)
    }

    // MARK: The request

    @Test func lookUpSendsOneGetWithBearer() async throws {
        let transport = FakeTransport()
        transport.enqueue(CallScript.whoami("1.3", label: "alex"))
        let result = try await lookUp(transport)
        #expect(result == .named("alex"))
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == .get)
        #expect(request.url.path == "/v1/whoami")
        #expect(request.headers["Authorization"] == "Bearer " + TestEnv.tokenText)
    }

    @Test func lookUpRethrowsCancellation() async throws {
        let transport = FakeTransport()
        transport.enqueue(CallScript.whoami("1.3"))
        let task = Task { () -> (any Error)? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await TestEnv.thrown { try await TokenHolder.lookUp(
                endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) }
        }
        let error = await task.value
        #expect(error is CancellationError)
        #expect(transport.requests.isEmpty)
    }

    @Test func cancellationAfterTheAnswerIsRethrown() async throws {
        let transport = FakeTransport()
        transport.setHandler { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return CallScript.whoami("1.3")
        }
        let task = Task { () -> (any Error)? in
            await TestEnv.thrown { try await TokenHolder.lookUp(
                endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) }
        }
        let error = await task.value
        #expect(error is CancellationError)
        #expect(transport.requests.count == 1)
    }

    @Test func cancellationWhileRunningIsRethrown() async throws {
        let transport = FakeTransport()
        transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await lookUp(transport) }
        #expect(error is CancellationError)
    }

    @Test func textsNeverHoldTheToken() {
        let all: [TokenHolderStatus] = [.checking, .named("alex"), .unnamed, .notReported, .unreachable, .rejected]
        for status in all { #expect(!status.text.contains(TestEnv.tokenText)) }
        #expect(TokenHolderStatus.checking.text == "Asking earmark whose token this is\u{2026}")
        #expect(TokenHolderStatus.unnamed.text == "earmark did not say whose token this is.")
        #expect(TokenHolderStatus.notReported.text
                == "This earmark does not say whose token this is. It needs version 1.2 or later.")
        #expect(TokenHolderStatus.unreachable.text == "Could not reach earmark to ask whose token this is.")
        #expect(TokenHolderStatus.rejected.text == "earmark no longer accepts the stored token.")
    }
}
