import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite struct PrivacyManifestTests {
    private func entries() throws -> [[String: Any]] {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: try Data(contentsOf: url), options: [], format: nil)
        let dict = try #require(plist as? [String: Any])
        return try #require(dict["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    }

    private func reasons(of category: String, in entries: [[String: Any]]) -> [String]? {
        entries.first { $0["NSPrivacyAccessedAPIType"] as? String == category }?["NSPrivacyAccessedAPITypeReasons"] as? [String]
    }

    @Test func declaresUserDefaultsSameAppOnly() throws {
        let all = try entries()
        #expect(reasons(of: "NSPrivacyAccessedAPICategoryUserDefaults", in: all) == ["CA92.1"])
        #expect(reasons(of: "NSPrivacyAccessedAPICategoryFileTimestamp", in: all) != nil)
    }
}
