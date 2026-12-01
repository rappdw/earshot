import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) @MainActor struct AppModelTests {
    private let readyScreen: AppScreen = PlatformExpectations.needsMeetingsFolder ? .chooseMeetingsFolder : .ready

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
            #expect(model.noticeText == "Choose the folder where earshot keeps your meetings.")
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

    #if os(macOS)
    @Test func macMissingOrBrokenBookmarkAsksForFolder() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = AppModel(services: t.services)
        await model.launch()
        #expect(model.screen == .chooseMeetingsFolder)
        #expect(model.noticeText == "Choose the folder where earshot keeps your meetings.")

        t.defaults.set(Data([1, 2, 3]), forKey: TestServices.bookmarkKey)
        await model.launch()
        #expect(model.screen == .chooseMeetingsFolder)
        #expect(model.noticeText?.contains("can no longer open the meetings folder") == true)
    }
    #endif
}
