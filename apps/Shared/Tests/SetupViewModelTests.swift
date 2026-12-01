import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) @MainActor struct SetupViewModelTests {
    private func model(_ t: TestServices, mode: String = "firstRun", hasToken: Bool = false,
                       saved: CallCounter = CallCounter()) -> SetupViewModel {
        SetupViewModel.forTesting(modeName: mode, services: t.services, hasStoredToken: hasToken,
                                  onSaved: { saved.bump() })
    }

    private func fill(_ m: SetupViewModel, _ t: TestServices) {
        m.addressText = t.baseURL
        m.tokenText = TestServices.tokenText
    }

    @Test func checkThenSave() async {
        let t = TestServices()
        defer { t.tearDown() }
        let saved = CallCounter()
        let m = model(t, saved: saved)
        fill(m, t)
        #expect(!m.canSave)
        await m.check()
        #expect(t.requestLines == ["GET /healthz", "GET /v1/whoami"])
        #expect(m.acceptedText == "earmark accepted the address and the token.")
        if PlatformExpectations.needsMeetingsFolder {
            #expect(!m.canSave)
            m.chooseMeetingsFolderForTesting(path: "~/Notes/meetings", bookmark: Data([1, 2, 3]))
        }
        #expect(m.canSave)
        let ok = await m.save()
        #expect(ok)
        #expect(saved.count == 1)
        #expect(t.tokenStore.storedText == TestServices.tokenText)
        #expect(t.defaults.string(forKey: TestServices.serverKey) == t.baseURL)
        #expect(m.tokenText == "")
        #expect(m.didSave)
        for text in t.storedValuesAsText { #expect(!text.contains(TestServices.tokenText)) }
        #expect(t.stubRequests[1].header("Authorization") == "Bearer \(TestServices.tokenText)")
        #expect(t.stubRequests[0].header("Authorization") == nil)
    }

    @Test func editingAfterCheckDisablesSave() async {
        let t = TestServices()
        defer { t.tearDown() }
        let m = model(t)
        fill(m, t)
        await m.check()
        if PlatformExpectations.needsMeetingsFolder {
            m.chooseMeetingsFolderForTesting(path: "~/x", bookmark: Data([1]))
        }
        #expect(m.canSave)
        m.tokenText = "another-token-0002"
        #expect(!m.canSave)
        #expect(m.acceptedText == nil)
    }

    @Test func nothingIsSentForABadAddressOrEmptyToken() async {
        let t = TestServices()
        defer { t.tearDown() }
        let m = model(t)
        m.addressText = "http://\(t.host)"
        m.tokenText = TestServices.tokenText
        await m.check()
        #expect(m.message == "The address must start with https://.")
        m.addressText = t.baseURL
        m.tokenText = ""
        await m.check()
        #expect(m.message == "Enter the token from the operator.")
        #expect(t.requestLines.isEmpty)
    }

    @Test func failuresShowPlainMessages() async {
        let unreachable = TestServices(handler: { _ in .fail(URLError(.cannotFindHost)) })
        defer { unreachable.tearDown() }
        let m = model(unreachable)
        fill(m, unreachable)
        await m.check()
        #expect(m.message?.hasPrefix("Could not reach earmark") == true)
        #expect(!m.canSave)

        let rejecting = TestServices(handler: { request in
            request.url.path == "/v1/whoami" ? .answer(status: 401) : StubScript.healthy(request)
        })
        defer { rejecting.tearDown() }
        let n = model(rejecting)
        fill(n, rejecting)
        await n.check()
        #expect(n.message == "earmark did not accept this token. Check it, or ask the operator for a new one.")
        #expect(!n.canSave)
        #expect(!(n.message ?? "").contains(TestServices.tokenText))
    }

    @Test func changeServerBlankTokenChecksStoredToken() async {
        let t = TestServices(storedToken: "stored-token-not-real-0002")
        defer { t.tearDown() }
        t.storeServer()
        let m = model(t, mode: "changeServer", hasToken: true)
        #expect(m.isTokenOptional)
        #expect(m.addressText == t.baseURL)
        await m.check()
        #expect(m.acceptedText != nil)
        #expect(t.stubRequests[1].header("Authorization") == "Bearer stored-token-not-real-0002")
        let ok = await m.save()
        #expect(ok)
        #expect(t.tokenStore.saveCount == 0)
        #expect(t.tokenStore.storedText == "stored-token-not-real-0002")
    }

    @Test func keychainSaveFailureShowsMessage() async {
        let t = TestServices(saveFailure: -34018)
        defer { t.tearDown() }
        let saved = CallCounter()
        let m = model(t, saved: saved)
        fill(m, t)
        await m.check()
        if PlatformExpectations.needsMeetingsFolder {
            m.chooseMeetingsFolderForTesting(path: "~/x", bookmark: Data([1]))
        }
        let ok = await m.save()
        #expect(!ok)
        #expect(m.message?.contains("TestFlight") == true)
        #expect(m.message?.contains("(error -34018)") == true)
        #expect(saved.count == 0)
        #expect(!m.didSave)
        #expect(t.storedKeys.isEmpty)
        #expect(t.tokenStore.storedText == nil)
        #expect(m.canSave)
    }

    #if os(macOS)
    @Test func macSaveStoresBookmark() async {
        let t = TestServices()
        defer { t.tearDown() }
        let m = model(t)
        fill(m, t)
        await m.check()
        m.chooseMeetingsFolderForTesting(path: "~/Notes/meetings", bookmark: Data([4, 5, 6]))
        #expect(m.meetingsFolderPath == "~/Notes/meetings")
        let ok = await m.save()
        #expect(ok)
        #expect(t.defaults.data(forKey: TestServices.bookmarkKey) == Data([4, 5, 6]))
    }
    #endif
}
