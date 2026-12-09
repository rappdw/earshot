import Foundation
import Testing
@testable import EarshotiOS

/// The app publishes the share setup into a device-only Keychain item, under a scratch service.
@MainActor @Suite(.serialized) struct ShareSetupWiringTests {
    private static let server = "https://earmark.example.invalid"

    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func readyWritesSetupRemovesLoadingLeaves() throws {
        let service = "earshot.tests.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-share-\(UUID().uuidString)")
        let file = dir.appendingPathComponent("Settings", isDirectory: true).appendingPathComponent("preferences.json")
        defer {
            try? KeychainItem(service: service, account: "share-setup").delete()
            try? FileManager.default.removeItem(at: dir)
        }
        func sync(_ ready: Bool?, server: String? = ShareSetupWiringTests.server) -> String? {
            ShareSetupPublisher.syncForTesting(ready: ready, service: service, preferencesFile: file, server: server,
                                               glossary: "Alex, earmark", language: "en")
        }

        let written = try #require(sync(true))
        let object = try #require(JSONSerialization.jsonObject(with: Data(written.utf8)) as? [String: Any])
        #expect(object["server"] as? String == Self.server)
        #expect(object["schema"] as? Int == 1)
        #expect(object["language"] as? String == "en")
        #expect(object["initial_prompt"] as? String == "Alex, earmark")
        #expect(Set(object.keys) == ["initial_prompt", "language", "schema", "server"], "no token, no link")

        #expect(sync(true) == written, "the same setup again is left as it is")
        #expect(sync(nil) == written, "while the app is still loading nothing changes")
        #expect(sync(true, server: nil) == nil, "no address, no setup")
        #expect(sync(true) == written)
        #expect(sync(false) == nil, "the setup screen removes it")
        #expect(sync(false) == nil)
        #expect(sync(nil) == nil)
    }
}
