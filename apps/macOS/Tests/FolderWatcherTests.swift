import Foundation
import Testing
@testable import EarshotMac

/// Real FSEvents on a temporary folder. The tests wait on a stream of reported
/// paths, never on a sleep.
struct FolderWatcherTests {
    private func makeBase() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // FSEvents reports real paths: /var is /private/var.
        return url.resolvingSymlinksInPath()
    }

    private func normalized(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    @Test(.timeLimit(.minutes(1))) func reportsAFolderCreatedInside() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { events in
            for event in events { continuation.yield(event.path) }
        })
        defer { watcher.stop() }
        try FileManager.default.createDirectory(
            at: base.appendingPathComponent("2026-11-28_090000_new", isDirectory: true),
            withIntermediateDirectories: true)
        var found = false
        for await path in stream where normalized(path) == base.path {
            found = true
            break
        }
        #expect(found)
    }

    @Test(.timeLimit(.minutes(1))) func reportsAFileWrittenInAMeetingFolder() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let meeting = base.appendingPathComponent("2026-11-28_090000_m", isDirectory: true)
        try FileManager.default.createDirectory(at: meeting, withIntermediateDirectories: true)
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { events in
            for event in events { continuation.yield(event.path) }
        })
        defer { watcher.stop() }
        try Data("notes".utf8).write(to: meeting.appendingPathComponent("notes.md"))
        var found = false
        for await path in stream where normalized(path) == meeting.path {
            found = true
            break
        }
        #expect(found)
    }

    @Test func stopCanBeCalledAgain() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { _ in })
        watcher.stop()
        watcher.stop()
    }
}
