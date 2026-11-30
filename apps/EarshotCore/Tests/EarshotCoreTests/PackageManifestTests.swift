import Foundation
import Testing

struct PackageManifestTests {
    private static func manifest() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
    }

    private func count(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    @Test func toolsVersionIsSixZero() throws {
        let first = try Self.manifest().split(separator: "\n", omittingEmptySubsequences: false).first
        #expect(first == "// swift-tools-version: 6.0")
    }

    @Test func languageModeIsSix() throws {
        #expect(try Self.manifest().contains("swiftLanguageModes: [.v6]"))
    }

    @Test func hasNoDependencies() throws {
        let m = try Self.manifest()
        #expect(!m.contains(".package("))
        #expect(!m.contains("unsafeFlags"))
        #expect(count(of: "dependencies:", in: m) == 1)
        #expect(m.contains(#"dependencies: ["EarshotCore"]"#))
    }

    @Test func hasOneProductAndOneTestTarget() throws {
        let m = try Self.manifest()
        #expect(count(of: ".library(", in: m) == 1)
        #expect(count(of: ".testTarget(", in: m) == 1)
    }
}
