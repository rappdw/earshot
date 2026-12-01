import Foundation
import Testing
@testable import EarshotiOS

@Suite(.serialized) struct DeviceFileProtectionTests {
    #if targetEnvironment(simulator)
    private static let isSimulator = true
    #else
    private static let isSimulator = false
    #endif
    private static let simulatorReason =
        "the simulator neither sets nor reports data protection classes (swift-foundation skips "
        + ".protectionKey under targetEnvironment(simulator)); run this on a device"

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func protectFolderExcludesFromBackup() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("audio.flac")
        try Data("x".utf8).write(to: file)
        #expect(try DeviceFileProtection.isExcludedFromBackup(folder) == false)

        try DeviceFileProtection.protectFolder(folder)

        // The exclusion is an attribute of the folder; it covers what the folder
        // holds, so a file inside does not carry the attribute itself.
        #expect(try DeviceFileProtection.isExcludedFromBackup(folder))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(.disabled(if: DeviceFileProtectionTests.isSimulator, Comment(rawValue: DeviceFileProtectionTests.simulatorReason)))
    func protectFolderSetsUntilFirstUnlock() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("audio.flac")
        try Data("x".utf8).write(to: file)

        try DeviceFileProtection.protectFolder(folder)

        #expect(try DeviceFileProtection.protection(of: folder) == .completeUntilFirstUserAuthentication)
        #expect(try DeviceFileProtection.protection(of: file) == .completeUntilFirstUserAuthentication)
    }

    @Test(.disabled(if: DeviceFileProtectionTests.isSimulator, Comment(rawValue: DeviceFileProtectionTests.simulatorReason)))
    func newFileTakesFolderProtectionClass() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try DeviceFileProtection.setProtection(.completeUnlessOpen, on: folder)

        // Write a temporary file in the folder, then rename it into place.
        let temporary = folder.appendingPathComponent(".tmp-\(UUID().uuidString)")
        let final = folder.appendingPathComponent("state.json")
        try Data("{}".utf8).write(to: temporary)
        try FileManager.default.moveItem(at: temporary, to: final)

        #expect(try DeviceFileProtection.protection(of: final) == .completeUnlessOpen)
    }
}
