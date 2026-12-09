import Foundation
import Testing
@testable import EarshotMac

/// Real FSEvents on a temporary folder. Each test waits at most about 20
/// seconds, makes a new change every second in case an early one was missed,
/// and on failure lists every path and flag that did arrive.
struct FolderWatcherTests {
    /// Every event the watcher reported, in order.
    private final class Reported: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []

        func add(_ events: [(path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)]) {
            lock.withLock {
                for event in events {
                    var flags: [String] = []
                    if event.mustScanSubDirs { flags.append("mustScanSubDirs") }
                    if event.dropped { flags.append("dropped") }
                    if event.rootChanged { flags.append("rootChanged") }
                    lines.append(event.path + " [" + flags.joined(separator: ",") + "]")
                }
            }
        }

        var description: String {
            let all = lock.withLock { lines }
            return all.isEmpty ? "nothing" : all.joined(separator: "; ")
        }

        var paths: [String] {
            lock.withLock { lines.map { line in line.components(separatedBy: " [").first ?? line } }
        }
    }

    private func makeBase() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return URL(fileURLWithPath: FolderWatcher.resolvedPath(url.path), isDirectory: true)
    }

    private func normalized(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// True once an event for `expected` arrived. Calls `change(round)` once a
    /// second for up to 20 rounds.
    private func waitForEvent(at expected: String, in reported: Reported,
                              change: (Int) throws -> Void) async throws -> Bool {
        for round in 0..<20 {
            try change(round)
            for _ in 0..<10 {
                if reported.paths.contains(where: { normalized($0) == expected }) { return true }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        return reported.paths.contains(where: { normalized($0) == expected })
    }

    @Test(.timeLimit(.minutes(1))) func reportsAFolderCreatedInside() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let reported = Reported()
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { events in reported.add(events) })
        defer { watcher.stop() }
        let found = try await waitForEvent(at: base.path, in: reported) { round in
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent("2026-11-28_090000_new\(round)", isDirectory: true),
                withIntermediateDirectories: true)
        }
        #expect(found, "expected an event for \(base.path); reported: \(reported.description)")
    }

    @Test(.timeLimit(.minutes(1))) func reportsAFileWrittenInAMeetingFolder() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let meeting = base.appendingPathComponent("2026-11-28_090000_m", isDirectory: true)
        try FileManager.default.createDirectory(at: meeting, withIntermediateDirectories: true)
        let reported = Reported()
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { events in reported.add(events) })
        defer { watcher.stop() }
        let found = try await waitForEvent(at: meeting.path, in: reported) { round in
            try Data("notes".utf8).write(to: meeting.appendingPathComponent("notes\(round).md"))
        }
        #expect(found, "expected an event for \(meeting.path); reported: \(reported.description)")
    }

    @Test(.timeLimit(.minutes(1))) func reportsEventsUnderEitherOfTwoPaths() async throws {
        let first = try makeBase()
        let second = try makeBase()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let reported = Reported()
        let watcher = try #require(FolderWatcher(paths: [first.path, second.path], latency: 0.1) { events in
            reported.add(events)
        })
        defer { watcher.stop() }
        let sawFirst = try await waitForEvent(at: first.path, in: reported) { round in
            try FileManager.default.createDirectory(
                at: first.appendingPathComponent("2026-11-28_090000_a\(round)", isDirectory: true),
                withIntermediateDirectories: true)
        }
        let sawSecond = try await waitForEvent(at: second.path, in: reported) { round in
            try FileManager.default.createDirectory(
                at: second.appendingPathComponent("2026-11-28_090000_b\(round)", isDirectory: true),
                withIntermediateDirectories: true)
        }
        #expect(sawFirst, "expected an event for \(first.path); reported: \(reported.description)")
        #expect(sawSecond, "expected an event for \(second.path); reported: \(reported.description)")
    }

    @Test func resolvedPathIsTheRealPath() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(FolderWatcher.resolvedPath(base.path) == base.path)
        #expect(FolderWatcher.resolvedPath(base.path + "/") == base.path)
        #expect(FolderWatcher.resolvedPath("/nonexistent-earshot-path") == "/nonexistent-earshot-path")
    }

    @Test func stopCanBeCalledAgain() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let watcher = try #require(FolderWatcher(path: base.path, latency: 0.1) { _ in })
        watcher.stop()
        watcher.stop()
    }
}
