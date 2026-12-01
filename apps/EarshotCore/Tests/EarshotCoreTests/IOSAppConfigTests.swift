import Foundation
import Testing

struct IOSAppConfigTests {
    private static var appsDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func plist(_ relativePath: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.appsDirectory.appendingPathComponent(relativePath))
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try #require(object as? [String: Any])
    }

    private func accessedAPIs() throws -> [[String: Any]] {
        let manifest = try plist("iOS/App/PrivacyInfo.xcprivacy")
        return try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    }

    @Test func backgroundModesIsAudioOnly() throws {
        let info = try plist("iOS/Support/Info.plist")
        #expect(info["UIBackgroundModes"] as? [String] == ["audio"])
    }

    @Test func entitlementsStayEmpty() throws {
        let entitlements = try plist("iOS/Support/EarshotiOS.entitlements")
        #expect(entitlements.isEmpty)
    }

    @Test func microphoneUsageIsPlain() throws {
        let info = try plist("iOS/Support/Info.plist")
        let text = try #require(info["NSMicrophoneUsageDescription"] as? String)
        #expect(!text.isEmpty)
        #expect(text.lowercased().contains("microphone"))
        #expect(!text.contains("\u{2014}"))
        #expect(text == "earshot records the room through the microphone so your meeting can be transcribed.")
    }

    @Test func privacyManifestDeclaresDiskSpace() throws {
        let entries = try accessedAPIs()
        func reasons(_ category: String) -> [[String]] {
            entries.filter { $0["NSPrivacyAccessedAPIType"] as? String == category }
                .compactMap { $0["NSPrivacyAccessedAPITypeReasons"] as? [String] }
        }
        #expect(reasons("NSPrivacyAccessedAPICategoryDiskSpace") == [["E174.1"]])
        #expect(reasons("NSPrivacyAccessedAPICategoryFileTimestamp") == [["C617.1"]])
        #expect(reasons("NSPrivacyAccessedAPICategoryUserDefaults") == [["CA92.1"]])
        #expect(entries.count == 3)
    }
}
