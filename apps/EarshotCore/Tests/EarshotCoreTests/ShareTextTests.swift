import Foundation
import Testing
import EarshotCore

struct ShareTextTests {
    private var source: String {
        get throws {
            try String(contentsOf: RepoFiles.packageRoot.appendingPathComponent("Sources/EarshotCore/ShareText.swift"),
                       encoding: .utf8)
        }
    }

    @Test func allTextsAreListedAndDistinct() throws {
        let declared = try source.components(separatedBy: "\n")
            .filter { $0.hasPrefix("    public static let ") }
            .filter { !$0.hasPrefix("    public static let appName") && !$0.hasPrefix("    public static let all") }
        #expect(ShareText.all.count == declared.count, "every constant is in ShareText.all")
        #expect(Set(ShareText.all).count == ShareText.all.count)
        #expect(ShareText.all.allSatisfy { !$0.isEmpty })
        #expect(!ShareText.all.contains(ShareText.appName))
    }

    @Test func noEmDash() {
        for text in ShareText.all + [ShareText.appName] {
            #expect(!text.contains("\u{2014}"), Comment(rawValue: text))
        }
    }

    @Test func appNameIsWrittenOnce() throws {
        #expect(ShareText.appName == "SoundMargin")
        let text = try source.lowercased()
        #expect(!text.contains("earshot"), "the name is not written here at all; appName is AppName.display")
        #expect(!text.contains("soundmargin"), "the name is not written here at all; appName is AppName.display")
        let naming = ShareText.all.filter { $0.contains(ShareText.appName) }
        #expect(naming.count >= 8)
    }

    @Test func notSetUpNamesTheApp() {
        #expect(ShareText.notSetUp.contains(ShareText.appName))
        #expect(ShareText.notSetUp.hasPrefix("Open \(ShareText.appName) first"))
    }

    @Test func tooLongNamesTheLimit() {
        #expect(ShareText.tooLong.contains(String(LinkAddress.maxCharacters)))
    }
}
