import Foundation
import Testing
import EarshotCore

struct MacBundleTypeTests {
    private static let identifier = "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle"

    private func plist(_ platform: String) throws -> NSDictionary {
        let url = RepoFiles.packageRoot.deletingLastPathComponent().appendingPathComponent("\(platform)/Support/Info.plist")
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try #require(object as? NSDictionary)
    }

    private func documentTypes() throws -> [[String: Any]] {
        try #require(try plist("macOS")["CFBundleDocumentTypes"] as? [[String: Any]])
    }

    @Test func exportedTypeMatchesTheIPhone() throws {
        let mac = try #require(try plist("macOS")["UTExportedTypeDeclarations"] as? NSArray)
        let phone = try #require(try plist("iOS")["UTExportedTypeDeclarations"] as? NSArray)
        #expect(mac.count == 1)
        #expect(mac.isEqual(phone))
        let type = try #require(mac.firstObject as? [String: Any])
        #expect(type["UTTypeIdentifier"] as? String == Self.identifier)
        let tags = try #require(type["UTTypeTagSpecification"] as? [String: Any])
        #expect(tags["public.filename-extension"] as? [String] == [MeetingBundle.fileExtension])
    }

    @Test func documentTypeIsOwnerOfTheBundleType() throws {
        let types = try documentTypes()
        #expect(types.count == 1)
        let type = try #require(types.first)
        #expect(type["LSItemContentTypes"] as? [String] == [Self.identifier])
        #expect(type["LSHandlerRank"] as? String == "Owner")
        #expect(type["CFBundleTypeRole"] as? String == "Viewer")
        #expect(type["CFBundleTypeName"] as? String == "earshot meeting")
    }

    @Test func noDocumentClassOrURLTypes() throws {
        let types = try documentTypes()
        let type = try #require(types.first)
        #expect(type["NSDocumentClass"] == nil)
        let mac = try plist("macOS")
        #expect(mac["CFBundleURLTypes"] == nil)
        #expect(mac["UTImportedTypeDeclarations"] == nil)
    }

    @Test func micAndCaptureKeysAreKept() throws {
        let mac = try plist("macOS")
        #expect(mac["NSMicrophoneUsageDescription"] is String)
        #expect(mac["NSAudioCaptureUsageDescription"] is String)
        #expect(mac["ITSAppUsesNonExemptEncryption"] as? Bool == false)
    }
}
