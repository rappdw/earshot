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
