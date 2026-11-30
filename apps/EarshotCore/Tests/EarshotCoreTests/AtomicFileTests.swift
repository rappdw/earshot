import Foundation
import Testing
import EarshotCore

struct AtomicFileTests {
    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    @Test func replacesByRename() throws {
        try withDirectory { dir in
            let target = dir.appendingPathComponent("a.txt")
            try Data("old".utf8).write(to: target)
            let link = dir.appendingPathComponent("link.txt")
            try hardLink(target, as: link)
            try AtomicFile.write(Data("new".utf8), to: target)
            #expect(try fileBytes(target) == Data("new".utf8))
            #expect(try fileBytes(link) == Data("old".utf8))
        }
    }

    @Test func createsWhenMissing() throws {
        try withDirectory { dir in
            let target = dir.appendingPathComponent("a.txt")
            try AtomicFile.write("héllo", to: target)
            #expect(try fileBytes(target) == Data("héllo".utf8))
        }
    }

    @Test func leavesNoTemporaryFiles() throws {
        try withDirectory { dir in
            let target = dir.appendingPathComponent("a.txt")
            try AtomicFile.write("one", to: target)
            try AtomicFile.write("two", to: target)
            #expect(TestEnv.contents(dir) == ["a.txt"])
        }
    }

    @Test func failureLeavesTargetAndNoTemp() throws {
        try withDirectory { dir in
            let missing = dir.appendingPathComponent("nope", isDirectory: true).appendingPathComponent("a.txt")
            #expect(throws: (any Error).self) { try AtomicFile.write("x", to: missing) }
            #expect(TestEnv.contents(dir).isEmpty)

            let folder = dir.appendingPathComponent("target", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: folder.appendingPathComponent("inner.txt"))
            #expect(throws: (any Error).self) { try AtomicFile.write("x", to: folder) }
            #expect(TestEnv.contents(dir) == ["target"])
            #expect(TestEnv.contents(folder) == ["inner.txt"])
            #expect(try fileBytes(folder.appendingPathComponent("inner.txt")) == Data("keep".utf8))
        }
    }

    @Test func temporaryNameIsHiddenInSameFolder() {
        let target = URL(fileURLWithPath: "/tmp/earshot-x/meeting.json")
        let a = AtomicFile.temporaryURL(for: target)
        let b = AtomicFile.temporaryURL(for: target)
        #expect(a.deletingLastPathComponent().path == "/tmp/earshot-x")
        #expect(a.lastPathComponent.hasPrefix(".meeting.json.tmp-"))
        #expect(a != b)
    }
}
