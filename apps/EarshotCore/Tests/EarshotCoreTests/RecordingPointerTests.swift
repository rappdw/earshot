import Foundation
import Testing
import EarshotCore

struct RecordingPointerTests {
    @Test func lineIsPrefixPathAndSlash() {
        let url = URL(fileURLWithPath: "/a/b/2026-11-28_090000_x", isDirectory: true)
        #expect(RecordingPointer.line(for: url) == "**Recording**: /a/b/2026-11-28_090000_x/")
        #expect(RecordingPointer.prefix == "**Recording**: ")
    }

    @Test func lineHasOneSlashWhateverTheURLSays() {
        let withSlash = URL(fileURLWithPath: "/a/b/x/")
        #expect(RecordingPointer.line(for: withSlash) == "**Recording**: /a/b/x/")
        let dotted = URL(fileURLWithPath: "/a/b/../b/x", isDirectory: true)
        #expect(RecordingPointer.line(for: dotted) == "**Recording**: /a/b/x/")
    }

    @Test func contextFolderIsInThePath() {
        let url = MeetingsRoot(url: URL(fileURLWithPath: "/Users/alex/Notes/meetings", isDirectory: true))
            .folder(for: .personal).appendingPathComponent("2026-11-28_090000_x", isDirectory: true)
        #expect(RecordingPointer.line(for: url) == "**Recording**: /Users/alex/Notes/meetings/personal/2026-11-28_090000_x/")
    }

    @Test func spacesAndUnicodeKeptVerbatim() {
        let url = URL(fileURLWithPath: "/Users/alex/My Notes/r\u{e9}union \u{65E5}\u{672C}/x y", isDirectory: true)
        #expect(RecordingPointer.line(for: url) == "**Recording**: /Users/alex/My Notes/r\u{e9}union \u{65E5}\u{672C}/x y/")
    }

    @Test func noTrailingNewline() {
        let line = RecordingPointer.line(for: URL(fileURLWithPath: "/a/x", isDirectory: true))
        #expect(!line.contains("\n"))
        #expect(!line.contains("\r"))
        #expect(line.hasSuffix("/"))
    }

    @Test func cliPrintsTheSameLine() throws {
        let script = try String(contentsOf: RepoFiles.repoRoot.appendingPathComponent("bin/earshot"), encoding: .utf8)
        #expect(script.contains("echo \"**Recording**: ${MEET_DIR}/\""))
        #expect(RecordingPointer.prefix + "${MEET_DIR}/" == "**Recording**: ${MEET_DIR}/")
    }
}
