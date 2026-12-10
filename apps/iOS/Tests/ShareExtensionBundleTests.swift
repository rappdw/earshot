import Foundation
import Testing
@testable import EarshotiOS

/// The share extension as built into the app under test: found in PlugIns, read through
/// Bundle(url:). Structure only; the extension's texts are EarshotCore's business.
@Suite(.serialized) struct ShareExtensionBundleTests {
    private func appex() throws -> Bundle {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL, "the app has a PlugIns folder")
        let url = plugIns.appendingPathComponent("EarshotShare.appex", isDirectory: true)
        return try #require(Bundle(url: url), "EarshotShare.appex is embedded")
    }

    private func info(_ bundle: Bundle) throws -> [String: Any] {
        try #require(bundle.infoDictionary)
    }

    @Test func embeddedExtensionHasTheRule() throws {
        let plist = try info(try appex())
        let extensionInfo = try #require(plist["NSExtension"] as? [String: Any])
        #expect(extensionInfo["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
        let principal = try #require(extensionInfo["NSExtensionPrincipalClass"] as? String)
        #expect(principal.hasSuffix(".ShareViewController"))
        #expect(!principal.contains("$"))
        let attributes = try #require(extensionInfo["NSExtensionAttributes"] as? [String: Any])
        let rule = try #require(attributes["NSExtensionActivationRule"] as? String, "a predicate string")
        #expect(!rule.contains("TRUEPREDICATE"))
        #expect(rule.contains("public.url"))
        #expect(rule.contains("public.file-url"))
        #expect(!rule.contains("$("), "Xcode expanded nothing that looks like a build setting")
        #expect(plist["UIBackgroundModes"] == nil)
    }

    @Test func extensionDisplayNameIsTheAppsName() throws {
        let name = try #require(try info(try appex())["CFBundleDisplayName"] as? String)
        #expect(!name.isEmpty)
        #expect(name == Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
    }

    @Test func extensionIsNamedSoundMargin() throws {
        let name = try info(try appex())["CFBundleDisplayName"] as? String
        #expect(name == "SoundMargin")
    }

    @Test func versionsAndIdentifiersMatchTheApp() throws {
        let plist = try info(try appex())
        let main = try #require(Bundle.main.infoDictionary)
        #expect(plist["CFBundleShortVersionString"] as? String == main["CFBundleShortVersionString"] as? String)
        #expect(plist["CFBundleVersion"] as? String == main["CFBundleVersion"] as? String)
        #expect(plist["CFBundleShortVersionString"] as? String != nil)
        let appID = try #require(Bundle.main.bundleIdentifier)
        #expect(try appex().bundleIdentifier == appID + ".share")
        let group = try #require(plist["EarshotAppGroup"] as? String)
        #expect(group == main["EarshotAppGroup"] as? String)
        #expect(group == "group." + appID)
        #expect(!group.contains("$"))
    }

    @Test func extensionBundlesItsManifest() throws {
        let bundle = try appex()
        let url = try #require(bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let object = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil)
        let manifest = try #require(object as? [String: Any])
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect((manifest["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    }
}
