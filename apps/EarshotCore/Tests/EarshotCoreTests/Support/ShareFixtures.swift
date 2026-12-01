import Foundation
import EarshotCore

/// A temp root and outgoing folder, with meetings that have chosen files.
struct ShareWorld {
    static let name = "2026-11-28_090000_weekly-sync"

    let dir: URL
    let root: URL
    let outgoing: URL

    init() throws {
        dir = try RepoFiles.temporaryDirectory()
        root = dir.appendingPathComponent("Meetings", isDirectory: true)
        outgoing = dir.appendingPathComponent("Outgoing", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: dir) }

    /// A finished meeting.json that started at `startedAt`.
    static func record(startedAt: String = "2026-11-28T09:00:00Z") -> Data {
        LibraryFixtures.record(title: "Weekly sync", startedAt: startedAt,
                               endedAt: "2026-11-28T10:00:00Z", durationSec: 3600)
    }

    /// The folder `name` under root holding exactly `files`.
    @discardableResult
    func meeting(_ name: String = ShareWorld.name, files: [String: Data]) throws -> MeetingFolder {
        let url = try LibraryFixtures.meeting(name, in: root, files: files)
        return MeetingFolder(url: url)
    }

    /// The names inside outgoing; empty when it does not exist.
    func packages() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: outgoing.path)) ?? []).sorted()
    }

    static func text(_ s: String) -> Data { Data(s.utf8) }

    /// The CLI's usual files, with audio.
    static func fullFiles(startedAt: String = "2026-11-28T09:00:00Z") -> [String: Data] {
        ["meeting.json": record(startedAt: startedAt),
         "transcript.json": LibraryFixtures.transcriptJSON(segments: [("Alex", 1, "hello")]),
         "transcript.md": text("# Weekly sync\r\n[a](https://e.invalid)\r\n"),
         "notes.md": text("## Summary\nAlex spoke.\n"),
         "far_remote.flac": Data(count: 3000)]
    }
}

/// Records what a share asked to protect, and can throw on one call.
final class ProtectLog: @unchecked Sendable {
    struct Call: Equatable {
        let path: String
        let children: [String]
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private let failingCall: Int?

    /// `failOn` is the 1-based number of the call that throws.
    init(failOn: Int? = nil) { failingCall = failOn }

    struct Refused: Error {}

    func record(_ url: URL) throws {
        let children = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        let number = lock.withLock { () -> Int in
            recorded.append(Call(path: url.path, children: children))
            return recorded.count
        }
        if number == failingCall { throw Refused() }
    }

    var calls: [Call] { lock.withLock { recorded } }
}
