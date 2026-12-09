import Foundation
import Testing
@testable import EarshotiOS

@Suite struct RecordingInfoPlistTests {
    @Test func backgroundAudioModeOnly() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        #expect(modes == ["audio"])
    }

    @Test func microphoneUsageIsPlain() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String ?? ""
        #expect(!text.isEmpty)
        #expect(text.lowercased().contains("microphone"))
        #expect(!text.contains("\u{2014}"))
        #expect(text.hasPrefix("SoundMargin "))
    }

    @Test func manifestDeclaresDiskSpace() throws {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: try Data(contentsOf: url), options: [], format: nil)
        let dict = try #require(plist as? [String: Any])
        let entries = try #require(dict["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        func reasons(_ category: String) -> [[String]] {
            entries.filter { $0["NSPrivacyAccessedAPIType"] as? String == category }
                .compactMap { $0["NSPrivacyAccessedAPITypeReasons"] as? [String] }
        }
        #expect(reasons("NSPrivacyAccessedAPICategoryDiskSpace") == [["E174.1"]])
        #expect(reasons("NSPrivacyAccessedAPICategoryFileTimestamp") == [["C617.1"]])
        #expect(reasons("NSPrivacyAccessedAPICategoryUserDefaults") == [["CA92.1"]])
    }
}
