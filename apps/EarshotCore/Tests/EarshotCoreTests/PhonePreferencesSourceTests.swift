import Foundation
import Testing
@testable import EarshotCore

/// Checks on the app sources, which cannot be compiled here. They read the
/// Swift files as text.
struct PhonePreferencesSourceTests {
    // MARK: Scanner

    /// One open `#if`. `inElse` is true once an `#else` or `#elseif` has begun,
    /// when the condition no longer describes the lines.
    struct Frame {
        var condition: String
        var inElse: Bool
        var isDebugOnly: Bool { !inElse && condition.contains("DEBUG") && !condition.contains("!DEBUG") }
    }

    struct SourceLine {
        let file: String
        let text: String
        let frames: [Frame]
        var isInDebug: Bool { frames.contains { $0.isDebugOnly } }
        func isInside(_ needle: String) -> Bool { frames.contains { !$0.inElse && $0.condition.contains(needle) } }
    }

    static func isComment(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
    }

    /// Every non-blank, non-comment, non-directive line with the `#if` stack it sits in.
    static func scan(_ source: String, file: String) -> [SourceLine] {
        var stack: [Frame] = []
        var lines: [SourceLine] = []
        for raw in source.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isComment(trimmed) { continue }
            if trimmed.hasPrefix("#if ") {
                stack.append(Frame(condition: String(trimmed.dropFirst(4)), inElse: false))
            } else if trimmed.hasPrefix("#elseif") || trimmed == "#else" {
                if !stack.isEmpty { stack[stack.count - 1].inElse = true }
            } else if trimmed == "#endif" || trimmed.hasPrefix("#endif ") {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                lines.append(SourceLine(file: file, text: trimmed, frames: stack))
            }
        }
        return lines
    }

    static var appsDirectory: URL { RepoFiles.repoRoot.appendingPathComponent("apps") }

    static func swiftFiles(under relative: String) throws -> [URL] {
        let root = appsDirectory.appendingPathComponent(relative)
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
    }

    static func appLines(_ roots: [String] = ["iOS/App", "Shared/Sources"]) throws -> [SourceLine] {
        var all: [SourceLine] = []
        for root in roots {
            for url in try swiftFiles(under: root) {
                let text = try String(contentsOf: url, encoding: .utf8)
                let name = url.path.replacingOccurrences(of: appsDirectory.path + "/", with: "")
                all.append(contentsOf: scan(text, file: name))
            }
        }
        return all
    }

    static func exitCodeViolations(_ lines: [SourceLine]) -> [String] {
        let exitCall = try? NSRegularExpression(pattern: #"\bexit\("#)
        return lines.filter { line in
            let range = NSRange(line.text.startIndex..., in: line.text)
            let mentionsExit = exitCall?.firstMatch(in: line.text, range: range) != nil
                || line.text.contains("DebugExitSwitch") || line.text.contains("DebugExitSection")
            return mentionsExit && !line.isInDebug
        }.map { "\($0.file): \($0.text)" }
    }

    // MARK: A1

    @Test func phoneFileIsUnderApplicationSupport() {
        let support = URL(fileURLWithPath: "/x/Application Support")
        let file = PhonePreferencesLocation.file(applicationSupport: support)
        #expect(file.path == "/x/Application Support/Settings/preferences.json")
        let meetings = PhoneMeetingsLocation.root(applicationSupport: support).path
        let staging = PhoneMeetingsLocation.uploadStaging(applicationSupport: support).path
        #expect(!file.path.hasPrefix(meetings + "/"))
        #expect(!file.path.hasPrefix(staging + "/"))
        #expect(file.path.hasPrefix(support.path + "/"))
    }

    @Test func standardDefaultsOnlyWhereAllowed() throws {
        let hits = try Self.appLines().filter { $0.text.contains("UserDefaults.standard") }
        #expect(!hits.isEmpty)
        let allowed: Set<String> = [
            "Shared/Sources/PhonePreferences.swift",
            "Shared/Sources/AppServices.swift",
            "iOS/App/Recording/RecorderModel.swift",
        ]
        let unexpected = hits.filter { !allowed.contains($0.file) }.map { "\($0.file): \($0.text)" }
        #expect(unexpected.isEmpty)
        for hit in hits where hit.file == "Shared/Sources/AppServices.swift" {
            #expect(hit.isInside("os(macOS)"), "AppServices uses UserDefaults.standard outside the macOS branch")
        }
        for hit in hits where hit.file == "iOS/App/Recording/RecorderModel.swift" {
            #expect(hit.isInDebug, "RecorderModel reads launch arguments outside Debug")
        }
        for hit in hits where hit.file == "Shared/Sources/PhonePreferences.swift" {
            #expect(hit.isInside("os(iOS)"))
        }
    }

    @Test func noAppStorage() throws {
        let hits = try Self.appLines(["iOS", "Shared", "macOS"]).filter {
            $0.text.contains("@AppStorage") || $0.text.contains("@SceneStorage")
        }
        #expect(hits.isEmpty)
    }

    @Test func phoneCodeReadsThroughTheFileStore() throws {
        let lines = try Self.appLines(["iOS/App/Transcription"])
        let access = lines.filter { $0.file.hasSuffix("PhoneEarmarkAccess.swift") }
        #expect(access.filter { $0.text.contains("PhonePreferences.shared") }.count == 2)
        #expect(access.filter { $0.text.contains("UserDefaults") }.isEmpty)
    }

    // MARK: A10

    @Test func exitCodeIsDebugOnly() throws {
        let lines = try Self.appLines()
        #expect(lines.contains { $0.text.contains("DebugExitSwitch") })
        #expect(Self.exitCodeViolations(lines).isEmpty)
    }

    @Test func debugExitFileIsWhollyDebug() throws {
        let url = Self.appsDirectory.appendingPathComponent("iOS/App/Transcription/DebugExitSwitch.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let meaningful = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !Self.isComment($0) }
        #expect(meaningful.first == "#if DEBUG")
        #expect(meaningful.last == "#endif")
        #expect(!meaningful.contains("#else"))
        #expect(meaningful.filter { $0.hasPrefix("#if") }.count == 1)
    }

    @Test func scannerFlagsUnguardedAndElseBranches() {
        let unguarded = Self.scan("func f() { exit(0) }\n", file: "a.swift")
        #expect(Self.exitCodeViolations(unguarded).count == 1)

        let inElse = Self.scan("#if DEBUG\nlet a = 1\n#else\nexit(0)\n#endif\n", file: "b.swift")
        #expect(Self.exitCodeViolations(inElse).count == 1)

        let notDebug = Self.scan("#if !DEBUG\nlet x = DebugExitSwitch.shared\n#endif\n", file: "c.swift")
        #expect(Self.exitCodeViolations(notDebug).count == 1)

        let guarded = Self.scan("#if os(iOS) && DEBUG\nDebugExitSection()\n#endif\n", file: "d.swift")
        #expect(Self.exitCodeViolations(guarded).isEmpty)

        let afterEndif = Self.scan("#if DEBUG\nlet a = 1\n#endif\nexit(0)\n", file: "e.swift")
        #expect(Self.exitCodeViolations(afterEndif).count == 1)

        let commented = Self.scan("// exit(0)\n/// DebugExitSwitch\n", file: "f.swift")
        #expect(Self.exitCodeViolations(commented).isEmpty)
    }
}
