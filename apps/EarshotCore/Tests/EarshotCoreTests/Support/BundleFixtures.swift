import Foundation
import EarshotCore

enum BundleFixtures {
    static let folderName = "2026-11-28_090000_weekly-sync"
    static let recordText = "{\n  \"title\": \"Weekly sync\",\n  \"mode\": \"remote\"\n}\n"

    /// The files a bundle may hold, with distinct contents.
    static func contents(of file: String) -> Data {
        switch file {
        case "meeting.json": return Data(recordText.utf8)
        case "transcript.json": return Data("{\"segments\": []}\n".utf8)
        case "transcript.md": return Data("# Weekly sync\n\nAlex: hello\n".utf8)
        case "notes.md": return Data("# Notes\n\n- one\n".utf8)
        default: return Data((0..<300).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ file.utf8.count) }) + Data(file.utf8)
        }
    }

    /// A meeting folder `name` under `parent` with the bundle files plus state and stray files.
    static func meeting(in parent: URL, name: String = folderName) throws -> MeetingFolder {
        let dir = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in ["meeting.json", "transcript.json", "transcript.md", "notes.md", "near_me.flac", "far_remote.flac",
                     ".earmark.json", ".earmark-summary.json", ".earshot-ignore", "other.txt",
                     ".meeting.json.tmp-x", "monitor_stereo.flac"] {
            try contents(of: file).write(to: dir.appendingPathComponent(file))
        }
        return MeetingFolder(url: dir)
    }

    /// Every path under `root` (hidden included), relative, with file bytes (nil for a directory).
    static func snapshot(_ root: URL) throws -> [String: Data?] {
        var result: [String: Data?] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            result[path] = isDirectory.boolValue ? .some(nil) : .some(try Data(contentsOf: url))
        }
        return result
    }

    /// An executable named `name` on PATH, or nil.
    static func tool(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let url = URL(fileURLWithPath: String(dir)).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    /// A temporary directory removed after `body`.
    static func withTemporaryDirectory<T>(_ body: (URL) throws -> T) throws -> T {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        return try body(dir)
    }

    /// A meetings root with one unrelated meeting in business/, and a source meeting outside it.
    struct World {
        let dir: URL
        let root: MeetingsRoot
        let source: MeetingFolder
        var export: URL { dir.appendingPathComponent("out.earshotmeeting") }
    }

    static func withWorld<T>(_ body: (World) throws -> T) throws -> T {
        try withTemporaryDirectory { dir in
            let rootURL = dir.appendingPathComponent("meetings", isDirectory: true)
            _ = try meeting(in: rootURL.appendingPathComponent("business"), name: "2026-01-02_030405_other")
            let source = try meeting(in: dir.appendingPathComponent("src"))
            return try body(World(dir: dir, root: MeetingsRoot(url: rootURL), source: source))
        }
    }
}
