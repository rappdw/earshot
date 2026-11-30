import Foundation
import Testing

/// The module named by each import declaration in `source`, in order.
func importedModules(in source: String) -> [String] {
    let kinds: Set<String> = ["typealias", "struct", "class", "enum", "protocol", "let", "var", "func"]
    var modules: [String] = []
    for rawLine in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        var line = Substring(rawLine.drop { $0 == " " || $0 == "\t" })
        if line.hasPrefix("//") { continue }
        // Strip leading attributes: @name, optionally (args), then whitespace.
        while line.hasPrefix("@") {
            var rest = line.dropFirst()
            rest = rest.drop { $0.isLetter || $0.isNumber || $0 == "_" }
            if rest.hasPrefix("(") {
                guard let close = rest.firstIndex(of: ")") else { break }
                rest = rest[rest.index(after: close)...]
            }
            line = rest.drop { $0 == " " || $0 == "\t" }
        }
        guard line.hasPrefix("import"), let next = line.dropFirst(6).first, next == " " || next == "\t" else { continue }
        var tokens = line.dropFirst(6).drop { $0 == " " || $0 == "\t" }
        let word = tokens.prefix { !($0 == " " || $0 == "\t" || $0 == ";") }
        if kinds.contains(String(word)) {
            tokens = tokens.dropFirst(word.count).drop { $0 == " " || $0 == "\t" }
        }
        let path = tokens.prefix { !($0 == " " || $0 == "\t" || $0 == ";") }
        let first = path.prefix { $0 != "." }
        if !first.isEmpty { modules.append(String(first)) }
    }
    return modules
}

let allowedImports: Set<String> = ["Foundation", "FoundationNetworking"]

struct SourceImportsTests {
    private static func sourcesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/EarshotCore")
    }

    private static func swiftFiles() -> [URL] {
        guard let e = FileManager.default.enumerator(at: sourcesDirectory(), includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    @Test func scanFindsSources() {
        let files = Self.swiftFiles()
        #expect(files.count >= 1)
        #expect(files.contains { $0.lastPathComponent == "HTTPTransport.swift" })
    }

    @Test func sourcesImportOnlyFoundation() throws {
        var bad: [String] = []
        for file in Self.swiftFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in importedModules(in: text) where !allowedImports.contains(m) {
                bad.append("\(file.lastPathComponent) imports \(m)")
            }
        }
        #expect(bad.isEmpty, "disallowed imports: \(bad.joined(separator: ", "))")
    }

    @Test func findsPlainImport() {
        #expect(importedModules(in: "import UIKit") == ["UIKit"])
    }

    @Test func findsAttributedImports() {
        let src = """
        @preconcurrency import AVFoundation
        @_exported import Combine
        @_spi(X) import Security
        @testable import Foo
        """
        #expect(importedModules(in: src) == ["AVFoundation", "Combine", "Security", "Foo"])
    }

    @Test func findsKindImport() {
        #expect(importedModules(in: "import struct Darwin.timeval") == ["Darwin"])
    }

    @Test func findsSubmoduleImport() {
        #expect(importedModules(in: "import UIKit.UIView") == ["UIKit"])
    }

    @Test func findsImportUnderCanImport() {
        #expect(importedModules(in: "#if canImport(UIKit)\nimport UIKit\n#endif") == ["UIKit"])
    }

    @Test func findsIndentedImport() {
        #expect(importedModules(in: "    \timport Network;") == ["Network"])
    }

    @Test func ignoresLineComments() {
        #expect(importedModules(in: "// import UIKit\n  // import Darwin").isEmpty)
    }

    @Test func ignoresIdentifiersStartingWithImport() {
        #expect(importedModules(in: "let importer = 1\nimportFile()\nimport_x()").isEmpty)
    }

    @Test func allowsFoundationNetworkingGuard() {
        let src = "import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif"
        let mods = importedModules(in: src)
        #expect(mods == ["Foundation", "FoundationNetworking"])
        #expect(mods.allSatisfy { allowedImports.contains($0) })
    }
}
