import Foundation
import Testing
import EarshotCore

struct SetupLinkSchemeTests {
    private func urlTypes(_ platform: String) throws -> NSArray {
        let url = RepoFiles.packageRoot.deletingLastPathComponent()
            .appendingPathComponent("\(platform)/Support/Info.plist")
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let info = try #require(object as? NSDictionary)
        return try #require(info["CFBundleURLTypes"] as? NSArray)
    }

    @Test(arguments: ["iOS", "macOS"])
    func bothAppsDeclareTheSetupScheme(platform: String) throws {
        let types = try urlTypes(platform)
        #expect(types.count == 1)
        let type = try #require(types.firstObject as? [String: Any])
        #expect(type.count == 3)
        #expect(type["CFBundleURLName"] as? String == "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.setup-link")
        #expect(type["CFBundleTypeRole"] as? String == "Editor")
        #expect(type["CFBundleURLSchemes"] as? [String] == [SetupLink.scheme])
    }

    @Test func urlTypesMatchBetweenApps() throws {
        let phone = try urlTypes("iOS")
        let mac = try urlTypes("macOS")
        #expect(phone.isEqual(mac))
    }
}
