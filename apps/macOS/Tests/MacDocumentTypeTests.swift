import Foundation
import Testing

@Suite struct MacDocumentTypeTests {
    @Test func builtInfoPlistExpandsTheIdentifier() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        #expect(types.count == 1)
        let type = try #require(types.first)
        let contentTypes = try #require(type["LSItemContentTypes"] as? [String])
        #expect(contentTypes.count == 1)
        let identifier = try #require(contentTypes.first)
        #expect(identifier.hasSuffix(".earshot.meeting-bundle"))
        #expect(!identifier.contains("$("))
        #expect(type["LSHandlerRank"] as? String == "Owner")

        let exported = try #require(Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]])
        let declared = exported.compactMap { $0["UTTypeIdentifier"] as? String }
        #expect(declared == [identifier])
    }
}
