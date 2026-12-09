import Foundation
import Testing
import EarshotCore

/// The iPhone app reads the clipboard only through the system's paste control (DESIGN 4.17).
/// (The share sheet's exclusion `.copyToPasteboard` is not a read.)
struct ClipboardRuleTests {
    private var apps: URL { RepoFiles.packageRoot.deletingLastPathComponent() }

    private func swiftFiles(under relative: String) -> [URL] {
        let base = apps.appendingPathComponent(relative)
        guard let walker = FileManager.default.enumerator(atPath: base.path) else { return [] }
        return (walker.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
            .map { base.appendingPathComponent($0) }
    }

    @Test func noAppSourceReadsThePasteboard() throws {
        let files = swiftFiles(under: "iOS/App") + swiftFiles(under: "iOS/Share") + swiftFiles(under: "iOS/Common")
            + swiftFiles(under: "Shared/Sources")
        #expect(!swiftFiles(under: "iOS/Share").isEmpty && !swiftFiles(under: "iOS/Common").isEmpty,
                "the scan finds the extension's sources")
        #expect(files.count > 10, "the scan found the app sources")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["UIPasteboard", "UIPasteControl.", "generalPasteboard"] {
                #expect(!text.contains(word), Comment(rawValue: "\(file.lastPathComponent) holds \(word)"))
            }
        }
    }

    @Test func addLinkSheetUsesPasteButton() throws {
        let sheet = apps.appendingPathComponent("iOS/App/Links/AddLinkSheet.swift")
        let text = try String(contentsOf: sheet, encoding: .utf8)
        #expect(text.contains("PasteButton("))
    }
}
