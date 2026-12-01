import Foundation
import Testing
@testable import EarshotiOS

@Suite(.serialized) struct PhonePreferencesTests {
    #if targetEnvironment(simulator)
    private static let isSimulator = true
    #else
    private static let isSimulator = false
    #endif
    private static let simulatorReason =
        "the simulator neither sets nor reports data protection classes (swift-foundation skips "
        + ".protectionKey under targetEnvironment(simulator)); run this on a device"

    private static let serverKey = "earshot.server-url"
    private static let settingsKey = "earshot.settings"
    private static let server = "https://earmark.example.invalid"
    private static let settings = Data(#"{"name":"Alex"}"#.utf8)

    private func makeSupport() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func makeSuite() throws -> (defaults: UserDefaults, name: String) {
        let name = "earshot.tests.\(UUID().uuidString.lowercased())"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func migratesSuiteIntoExcludedFile() throws {
        let support = try makeSupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Self.server, forKey: Self.serverKey)
        defaults.set(Self.settings, forKey: Self.settingsKey)

        let file = PhonePreferences.makeForTesting(applicationSupport: support, legacy: defaults)

        let stored = PhonePreferences.storedForTesting(fileURL: file)
        #expect(stored.server == Self.server)
        #expect(stored.settings == Self.settings)
        let leftovers = (defaults.persistentDomain(forName: name) ?? [:]).keys.filter { $0.hasPrefix("earshot.") }
        #expect(leftovers.isEmpty)
        #expect(defaults.string(forKey: Self.serverKey) == nil)
        #expect(defaults.data(forKey: Self.settingsKey) == nil)
        let folder = file.deletingLastPathComponent()
        #expect(folder.lastPathComponent == "Settings")
        let excluded = try DeviceFileProtection.isExcludedFromBackup(folder)
        #expect(excluded)
    }

    @Test(.disabled(if: PhonePreferencesTests.isSimulator, Comment(rawValue: PhonePreferencesTests.simulatorReason)))
    func folderIsProtectedUntilFirstUnlock() throws {
        let support = try makeSupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Self.server, forKey: Self.serverKey)

        let file = PhonePreferences.makeForTesting(applicationSupport: support, legacy: defaults)

        let folderClass = try DeviceFileProtection.protection(of: file.deletingLastPathComponent())
        let fileClass = try DeviceFileProtection.protection(of: file)
        #expect(folderClass == .completeUntilFirstUserAuthentication)
        #expect(fileClass == .completeUntilFirstUserAuthentication)
    }

    @Test func appDefaultsHoldNoEarshotKeys() throws {
        _ = PhonePreferences.shared
        let identifier = try #require(Bundle.main.bundleIdentifier)
        let domain = UserDefaults.standard.persistentDomain(forName: identifier) ?? [:]
        #expect(domain.keys.filter { $0.hasPrefix("earshot.") }.isEmpty)
    }
}
