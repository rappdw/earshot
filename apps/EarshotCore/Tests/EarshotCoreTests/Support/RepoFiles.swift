import Foundation

enum RepoFiles {
    /// apps/EarshotCore, found from this file's path.
    static var packageRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }
    /// The repository root, two levels above the package.
    static var repoRoot: URL {
        packageRoot.deletingLastPathComponent().deletingLastPathComponent()
    }
    /// tests/fixtures, shared with the Python tests.
    static var sharedFixtures: URL { repoRoot.appendingPathComponent("tests/fixtures") }
    static var fixtures: URL { packageRoot.appendingPathComponent("Tests/Fixtures") }
    static var contract: URL {
        packageRoot.deletingLastPathComponent().appendingPathComponent("contract/api-v1.md")
    }

    /// A new unique directory under the temp directory. The caller removes it.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
