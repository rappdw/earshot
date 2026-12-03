import Foundation
import Testing
@testable import EarshotMac

@MainActor @Suite struct ImportPresetTests {
    private func withFolders(_ body: (_ base: URL, _ root: URL) throws -> Void) throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-preset-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try body(base, root)
    }

    /// A meeting folder whose meeting.json holds `contextLine` (or nothing), as a bundle.
    private func bundle(in base: URL, name: String, contextLine: String?) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let extra = contextLine.map { ",\n  \($0)" } ?? ""
        let text = "{\n  \"title\": \"Weekly sync\",\n  \"mode\": \"in-person\"\(extra)\n}\n"
        try Data(text.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        let out = base.appendingPathComponent("\(name).earshotmeeting")
        try MacBundleImportModel.writeBundleForTesting(meetingFolder: folder, to: out)
        return out
    }

    @Test func presetFollowsBundleContext() throws {
        try withFolders { base, root in
            let personal = try bundle(in: base, name: "2026-11-28_090000_a", contextLine: "\"context\": \"personal\"")
            let plain = try bundle(in: base, name: "2026-11-28_100000_b", contextLine: nil)
            #expect(MacBundleImportModel.presetForTesting(bundle: personal, meetingsRoot: root,
                                                          defaultContext: "business") == "personal")
            #expect(MacBundleImportModel.presetForTesting(bundle: plain, meetingsRoot: root,
                                                          defaultContext: nil) == "root")
            #expect(MacBundleImportModel.presetForTesting(bundle: plain, meetingsRoot: root,
                                                          defaultContext: "personal") == "personal")
            #expect(MacBundleImportModel.presetForTesting(bundle: plain, meetingsRoot: root,
                                                          defaultContext: "business") == "business")
        }
    }
}
