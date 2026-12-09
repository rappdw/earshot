import Foundation
import Testing
import EarshotCore

struct IOSShareTypeTests {
    private func info() throws -> [String: Any] {
        let url = RepoFiles.packageRoot.deletingLastPathComponent().appendingPathComponent("iOS/Support/Info.plist")
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try #require(object as? [String: Any])
    }

    @Test func meetingBundleTypeIsExported() throws {
        let plist = try info()
        let types = try #require(plist["UTExportedTypeDeclarations"] as? [[String: Any]])
        #expect(types.count == 1)
        let type = try #require(types.first)
        #expect(type["UTTypeIdentifier"] as? String == "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle")
        #expect(type["UTTypeDescription"] as? String == "SoundMargin meeting")
        #expect(type["UTTypeConformsTo"] as? [String] == ["public.data"])
        let tags = try #require(type["UTTypeTagSpecification"] as? [String: Any])
        #expect(tags["public.filename-extension"] as? [String] == [MeetingBundle.fileExtension])
        #expect(tags.count == 1)
    }

    @Test func iPhoneOpensNoDocuments() throws {
        let plist = try info()
        for key in ["CFBundleDocumentTypes", "UTImportedTypeDeclarations",
                    "LSSupportsOpeningDocumentsInPlace", "UIFileSharingEnabled"] {
            #expect(plist[key] == nil, "\(key) must not be set")
        }
    }
}
