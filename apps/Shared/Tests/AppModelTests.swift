import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) @MainActor struct AppModelTests {
    private let readyScreen: AppScreen = PlatformExpectations.needsMeetingsFolder ? .chooseMeetingsFolder : .ready

    @Test func settingsSheetClosedCallsHook() {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        var calls = 0
        model.onSettingsSheetClosed = { calls += 1 }
        model.settingsSheetClosed()
        #expect(calls == 1)
    }

    @Test func launchWithoutServerShowsSetup() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        #expect(model.screen == .loading)
        await model.launch()
        #expect(model.screen == .setup)
        #expect(model.setupModeName == "firstRun")
        #expect(model.noticeText == nil)
    }

    @Test func launchWithServerAndToken() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == readyScreen)
        if PlatformExpectations.needsMeetingsFolder {
            #expect(model.noticeText == "Choose the folder where SoundMargin keeps your meetings.")
        }
    }

    @Test func launchWithServerWithoutToken() async {
        let t = TestServices()
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == .setup)
        #expect(model.setupModeName == "replaceToken")
        #expect(model.noticeText == "No earmark token is stored on this device. Enter your token.")
    }

    @Test func keychainReadFailureShowsNotice() async {
        let t = TestServices(readFailure: -34018)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == .setup)
        #expect(model.setupModeName == "replaceToken")
        #expect(model.noticeText?.contains("(error -34018)") == true)
        #expect(model.noticeText?.contains("TestFlight") == true)
    }

    @Test func replaceTokenModeKeepsAddress() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        let setup = model.makeSetupModelForTesting(modeName: "replaceToken")
        #expect(!setup.isAddressEditable)
        #expect(setup.addressText == t.baseURL)
    }

    @Test func rejectedTokenRoutesToTokenScreen() async {
        let t = TestServices(storedToken: TestServices.tokenText, handler: { _ in .answer(status: 401) })
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == readyScreen)
        let status = await model.sendForTesting(url: URL(string: "https://\(t.host)/v1/whoami")!,
                                                token: TestServices.tokenText)
        #expect(status == 401)
        #expect(model.screen == .setup)
        #expect(model.setupModeName == "replaceToken")
        #expect(model.noticeText == "earmark no longer accepts the stored token. Enter a new one from the operator.")
    }

    @Test func unauthenticated401DoesNotRoute() async {
        let t = TestServices(storedToken: TestServices.tokenText, handler: { _ in .answer(status: 401) })
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        let status = await model.sendForTesting(url: URL(string: "https://\(t.host)/healthz")!, token: nil)
        #expect(status == 401)
        #expect(model.screen == readyScreen)
    }

    @Test func savedSetupLaunchesAgain() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == .setup)
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        setup.addressText = t.baseURL
        setup.tokenText = TestServices.tokenText
        await setup.check()
        if PlatformExpectations.needsMeetingsFolder {
            setup.chooseMeetingsFolderForTesting(path: "~/x", bookmark: Data([1]))
        }
        let ok = await setup.save()
        #expect(ok)
        // The token is in the store and the server is stored, so the route
        // moved on from first-run setup.
        #expect(model.screen == readyScreen)
    }

    // MARK: Setup links

    private static let alreadySetUpText =
        "SoundMargin is already set up. To use another earmark address, open Settings and change it there."
    private static let invalidLinkText = "This setup link is not valid. Ask the operator for a new one, or type the address."

    private func link(for baseURL: String, extra: String = "") -> URL {
        let encoded = baseURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "earshot://setup?url=" + encoded + extra)!
    }

    @Test func setupLinkFillsFirstRunAddress() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.takeSetupLink(link(for: t.baseURL)))
        #expect(model.linkedAddressText == t.baseURL)
        #expect(model.linkMessage == nil)
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        #expect(setup.addressText == t.baseURL)
        #expect(setup.tokenText == "")
        #expect(setup.linkNoticeText != nil)
        #expect(setup.canSave == false)
        #expect(t.requestLines.isEmpty)
    }

    @Test func setupLinkReachesAShowingSetupModel() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        setup.tokenText = TestServices.tokenText
        #expect(model.takeSetupLink(link(for: t.baseURL)))
        setup.useLinkedAddressForTesting(t.baseURL)
        #expect(setup.addressText == t.baseURL)
        #expect(setup.tokenText == TestServices.tokenText)
    }

    @Test func setupLinkBeforeLaunchIsHeld() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        #expect(model.takeSetupLink(link(for: t.baseURL)))
        #expect(model.linkedAddressText == nil)
        #expect(model.linkMessage == nil)
        await model.launch()
        #expect(model.linkedAddressText == t.baseURL)
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        #expect(setup.addressText == t.baseURL)
    }

    @Test func setupLinkBeforeLaunchIsRefusedOnceSetUp() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        #expect(model.takeSetupLink(link(for: "https://other.earmark.example.invalid")))
        await model.launch()
        #expect(model.linkedAddressText == nil)
        #expect(model.linkMessage == Self.alreadySetUpText)
        #expect(t.defaults.string(forKey: TestServices.serverKey) == t.baseURL)
    }

    @Test func setupLinkWhenReadyIsRefused() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.takeSetupLink(link(for: "https://other.earmark.example.invalid")))
        #expect(model.linkMessage == Self.alreadySetUpText)
        #expect(model.linkedAddressText == nil)
        #expect(t.defaults.string(forKey: TestServices.serverKey) == t.baseURL)
        model.dismissLinkMessage()
        #expect(model.linkMessage == nil)
    }

    @Test func setupLinkOnTheTokenScreenIsRefused() async {
        let t = TestServices()
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.setupModeName == "replaceToken")
        #expect(model.takeSetupLink(link(for: "https://other.earmark.example.invalid")))
        #expect(model.linkMessage == Self.alreadySetUpText)
        #expect(model.linkedAddressText == nil)
        let setup = model.makeSetupModelForTesting(modeName: "replaceToken")
        #expect(setup.addressText == t.baseURL)
        let change = model.makeSetupModelForTesting(modeName: "changeServer")
        #expect(change.addressText == t.baseURL)
        #expect(change.linkNoticeText == nil)
    }

    @Test func setupLinkWithTokenIsRefused() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.takeSetupLink(link(for: t.baseURL, extra: "&token=abc")))
        #expect(model.linkMessage == Self.invalidLinkText)
        #expect(model.linkedAddressText == nil)
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        #expect(setup.addressText == "")
    }

    @Test func nonSetupURLIsNotTaken() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(!model.takeSetupLink(URL(fileURLWithPath: "/tmp/a.earshotmeeting")))
        #expect(model.linkMessage == nil)
        #expect(model.linkedAddressText == nil)
    }

    @Test func linkedAddressIsDroppedOnceSetUp() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.takeSetupLink(link(for: t.baseURL)))
        #expect(model.linkedAddressText == t.baseURL)
        let setup = model.makeSetupModelForTesting(modeName: "firstRun")
        setup.tokenText = TestServices.tokenText
        await setup.check()
        if PlatformExpectations.needsMeetingsFolder {
            setup.chooseMeetingsFolderForTesting(path: "~/x", bookmark: Data([1]))
        }
        let saved = await setup.save()
        #expect(saved)
        #expect(model.linkedAddressText == nil)
    }

    @Test func settingsLookup401RoutesToTokenScreen() async {
        let t = TestServices(storedToken: TestServices.tokenText, handler: { request in
            request.url.path == "/v1/whoami" ? .answer(status: 401) : StubScript.healthy(request)
        })
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        let settings = model.makeSettingsModel()
        await settings.load()
        #expect(model.screen == .setup)
        #expect(model.noticeText == "earmark no longer accepts the stored token. Enter a new one from the operator.")
        #expect(settings.holderText == "earmark no longer accepts the stored token.")
    }

    #if os(macOS)
    @Test func macMissingOrBrokenBookmarkAsksForFolder() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == .chooseMeetingsFolder)
        #expect(model.noticeText == "Choose the folder where SoundMargin keeps your meetings.")

        t.defaults.set(Data([1, 2, 3]), forKey: TestServices.bookmarkKey)
        await model.launch()
        #expect(model.screen == .chooseMeetingsFolder)
        #expect(model.noticeText?.contains("can no longer open the meetings folder") == true)
    }
    #endif
}
