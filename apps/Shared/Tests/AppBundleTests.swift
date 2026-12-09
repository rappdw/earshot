import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite struct AppBundleTests {
    @Test func bundleIdentifierIsResolved() {
        let id = Bundle.main.bundleIdentifier ?? ""
        #expect(id.hasSuffix(PlatformExpectations.bundleIDSuffix))
        #expect(!id.contains("$"))
    }

    @Test func displayNameIsSoundMargin() {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        #expect(name == "SoundMargin")
    }

    @Test func minimumOSIs26() {
        let value = Bundle.main.infoDictionary?[PlatformExpectations.minimumOSKey] as? String
        #expect(value == "26.0")
    }

    @Test func partialInfoPlistIsMerged() {
        let value = Bundle.main.infoDictionary?["ITSAppUsesNonExemptEncryption"] as? Bool
        #expect(value == false)
    }

    @Test func privacyManifestIsBundled() throws {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let dict = try #require(plist as? [String: Any])
        #expect(dict["NSPrivacyTracking"] as? Bool == false)
        #expect((dict["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((dict["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    }

    @Test func appIconIsCompiled() {
        let info = Bundle.main.infoDictionary ?? [:]
        #expect(PlatformExpectations.iconName(info) == "AppIcon")
        #expect(Bundle.main.url(forResource: "Assets", withExtension: "car") != nil)
    }

    @Test func versionComesFromBuildSettings() {
        #expect(AppInfo.version() == "0.1.0 (1)")
    }

    @Test func linksEarshotCore() {
        #expect(AppInfo.contextNames == ["business", "personal"])
    }
}
