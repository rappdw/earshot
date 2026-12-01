import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) @MainActor struct SettingsViewModelTests {
    @Test func showsTokenStoredNeverValue() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.tokenStatusText == "A token is stored on this device.")
        #expect(model.hasStoredToken)
        #expect(model.serverText == t.baseURL)
        let strings = [model.serverText, model.tokenStatusText, model.userName, model.glossary,
                       model.message ?? "", model.meetingsFolderPath ?? "", model.languageCode ?? "",
                       model.defaultContextName ?? ""]
        for text in strings { #expect(!text.contains(TestServices.tokenText)) }

        let empty = TestServices()
        defer { empty.tearDown() }
        let none = SettingsViewModel(services: empty.services)
        await none.load()
        #expect(none.tokenStatusText == "No token is stored on this device.")
        #expect(!none.hasStoredToken)
        #expect(none.serverText == "Not set up")
    }

    @Test func unreadableTokenShowsKeychainMessage() async {
        let t = TestServices(readFailure: -34018)
        defer { t.tearDown() }
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.tokenStatusText.contains("(error -34018)"))
        #expect(model.tokenStatusText.contains("TestFlight"))
        #expect(!model.hasStoredToken)
    }

    @Test func showsWhoseTokenFromWhoami() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.holderText == "The stored token belongs to alex.")
        #expect(t.requestLines == ["GET /v1/whoami"])
        #expect(t.stubRequests.first?.header("Authorization") == "Bearer " + TestServices.tokenText)
    }

    @Test func noTokenAsksNothing() async {
        let t = TestServices()
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.holderText == nil)
        #expect(t.requestLines.isEmpty)
    }

    @Test func noServerAsksNothing() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.holderText == nil)
        #expect(t.requestLines.isEmpty)
    }

    @Test func rejectedTokenShowsRejectedText() async {
        let t = TestServices(storedToken: TestServices.tokenText, handler: { _ in .answer(status: 401) })
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.holderText == "earmark no longer accepts the stored token.")
    }

    @Test func unreachableEarmarkShowsUnreachableText() async {
        let t = TestServices(storedToken: TestServices.tokenText, handler: { _ in .fail(URLError(.notConnectedToInternet)) })
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(model.holderText == "Could not reach earmark to ask whose token this is.")
        #expect(!(model.holderText ?? "").contains(TestServices.tokenText))
    }

    @Test func holderTextIsAskedAgainOnEachLoad() async {
        let t = TestServices(storedToken: TestServices.tokenText)
        defer { t.tearDown() }
        t.storeServer()
        let model = SettingsViewModel(services: t.services)
        await model.load()
        await model.load()
        #expect(t.requestLines == ["GET /v1/whoami", "GET /v1/whoami"])
    }

    @Test func savesSettingsAsJSON() async throws {
        let t = TestServices()
        defer { t.tearDown() }
        let model = SettingsViewModel(services: t.services)
        await model.load()
        #expect(!model.hasChanges)
        model.userName = "  Alex "
        model.glossary = "a, b"
        model.languageCode = "EN"
        model.defaultContextName = "personal"
        model.audioRetentionDays = 30
        #expect(model.hasChanges)
        #expect(model.save())
        let data = try #require(t.defaults.data(forKey: TestServices.settingsKey))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["user_name"] as? String == "Alex")
        #expect(object["glossary"] as? String == "a, b")
        #expect(object["language"] as? String == "en")
        #expect(object["default_context"] as? String == "personal")
        #expect(object["audio_retention_days"] as? Int == 30)
        #expect(!model.hasChanges)
        #expect(t.defaults.string(forKey: TestServices.serverKey) == nil)
    }

    @Test func refusalShowsMessageAndWritesNothing() async {
        let t = TestServices()
        defer { t.tearDown() }
        let model = SettingsViewModel(services: t.services)
        await model.load()
        model.audioRetentionDays = 3651
        #expect(!model.save())
        #expect(model.message == "Keep audio for 0 to 3650 days. 0 keeps it forever.")
        #expect(t.defaults.data(forKey: TestServices.settingsKey) == nil)
        model.revert()
        #expect(model.message == nil)
        #expect(!model.hasChanges)
    }

    @Test func retentionShownPerPlatform() {
        let t = TestServices()
        defer { t.tearDown() }
        let model = SettingsViewModel(services: t.services)
        #expect(model.showsRetention == PlatformExpectations.showsRetention)
        #expect(model.showsMeetingsFolder == PlatformExpectations.needsMeetingsFolder)
    }
}
