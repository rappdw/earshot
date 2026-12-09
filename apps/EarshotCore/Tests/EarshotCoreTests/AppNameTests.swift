import Foundation
import Testing
import EarshotCore

/// The name a person sees (step 24x). Swift holds it once, in AppName; project.yml and
/// the Info.plists hold it too, and these tests pin that they agree.
struct AppNameTests {
    private var apps: URL { RepoFiles.packageRoot.deletingLastPathComponent() }

    private func text(_ relative: String) throws -> String {
        try String(contentsOf: apps.appendingPathComponent(relative), encoding: .utf8)
    }

    private func plist(_ relative: String) throws -> [String: Any] {
        let data = try Data(contentsOf: apps.appendingPathComponent(relative))
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try #require(object as? [String: Any])
    }

    /// The lines of a target's block in project.yml (2-space indent), without the header.
    private func block(_ target: String) throws -> [String] {
        let lines = try text("project.yml").components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0 == "  \(target):" }, "no target \(target)")
        var out: [String] = []
        for line in lines[(start + 1)...] {
            let indent = line.prefix { $0 == " " }.count
            if !line.trimmingCharacters(in: .whitespaces).isEmpty && indent <= 2 { break }
            out.append(line)
        }
        return out
    }

    private func targetNames() throws -> [String] {
        let lines = try text("project.yml").components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0 == "targets:" })
        var names: [String] = []
        for line in lines[(start + 1)...] {
            if !line.isEmpty && !line.hasPrefix(" ") { break }
            if line.hasPrefix("  "), !line.hasPrefix("   "), line.hasSuffix(":") {
                names.append(String(line.dropFirst(2).dropLast()))
            }
        }
        return names
    }

    private func has(_ lines: [String], _ line: String) -> Bool {
        lines.contains { $0.trimmingCharacters(in: .whitespaces) == line }
    }

    @Test func displayIsSoundMargin() {
        #expect(AppName.display == "SoundMargin")
    }

    @Test func shareTextUsesTheName() {
        #expect(ShareText.appName == AppName.display)
    }

    @Test func macTargetIsRenamedAndKeepsItsModule() throws {
        let name = AppName.display
        let mac = try block("EarshotMac")
        #expect(has(mac, "productName: \(name)"))
        #expect(has(mac, "PRODUCT_NAME: \(name)"))
        #expect(has(mac, "PRODUCT_MODULE_NAME: EarshotMac"), "tests keep @testable import EarshotMac")
        #expect(has(mac, "PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"))
        let tests = try block("EarshotMacTests")
        #expect(has(tests, "TEST_HOST: $(BUILT_PRODUCTS_DIR)/\(name).app/Contents/MacOS/\(name)"))
        for target in try targetNames() {
            let lines = try block(target)
            for key in ["productName:", "PRODUCT_NAME:", "PRODUCT_MODULE_NAME:", "TEST_HOST:"] {
                let hit = lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix(key) }
                let allowed = (target == "EarshotMac" && key != "TEST_HOST:")
                    || (target == "EarshotMacTests" && key == "TEST_HOST:")
                #expect(hit == allowed, Comment(rawValue: "\(target) \(key)"))
            }
        }
    }

    @Test func usageTextsNameTheApp() throws {
        let phone = try plist("iOS/Support/Info.plist")
        #expect(phone["NSMicrophoneUsageDescription"] as? String
                == "\(AppName.display) records the room through the microphone so your meeting can be transcribed.")
        let mac = try plist("macOS/Support/Info.plist")
        #expect(mac["NSMicrophoneUsageDescription"] as? String
                == "\(AppName.display) records your microphone so what you say in a meeting can be transcribed.")
        #expect(mac["NSAudioCaptureUsageDescription"] as? String
                == "\(AppName.display) records the call audio playing on this Mac so the other side of a meeting can be transcribed.")
    }

    @Test func meetingTypeIsNamedForTheApp() throws {
        let want = "\(AppName.display) meeting"
        for platform in ["iOS", "macOS"] {
            let info = try plist("\(platform)/Support/Info.plist")
            let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
            #expect(types.first?["UTTypeDescription"] as? String == want, Comment(rawValue: platform))
        }
        let mac = try plist("macOS/Support/Info.plist")
        let documents = try #require(mac["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documents.first?["CFBundleTypeName"] as? String == want)
    }
}

struct MeetingBundleErrorTextTests {
    @Test func notABundleReadsWithTheRightArticle() {
        #expect(MeetingBundleError.notABundle(reason: "no meeting.json").description
                == "this file is not a SoundMargin meeting bundle (no meeting.json)")
    }
}
