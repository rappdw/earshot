import Foundation
import Testing
import EarshotCore

/// The share extension's configuration files, read from the repository (DESIGN 4.18).
struct ShareExtensionConfigTests {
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

    private func has(_ lines: [String], _ line: String) -> Bool {
        lines.contains { $0.trimmingCharacters(in: .whitespaces) == line }
    }

    private func swiftFiles(under relative: String) -> [URL] {
        let base = apps.appendingPathComponent(relative)
        guard let walker = FileManager.default.enumerator(atPath: base.path) else { return [] }
        return (walker.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
            .map { base.appendingPathComponent($0) }
    }

    // MARK: Activation

    @Test func activationRuleIsAWebLinkPredicate() throws {
        let info = try plist("iOS/Support/EarshotShare-Info.plist")
        #expect(Set(info.keys) == ["EarshotAppGroup", "NSExtension"], "no background modes, usage strings or names")
        #expect(info["UIBackgroundModes"] == nil)
        let extensionInfo = try #require(info["NSExtension"] as? [String: Any])
        #expect(Set(extensionInfo.keys) == ["NSExtensionPointIdentifier", "NSExtensionPrincipalClass",
                                            "NSExtensionAttributes"])
        #expect(extensionInfo["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
        #expect(extensionInfo["NSExtensionPrincipalClass"] as? String == "$(PRODUCT_MODULE_NAME).ShareViewController")
        let attributes = try #require(extensionInfo["NSExtensionAttributes"] as? [String: Any])
        #expect(Set(attributes.keys) == ["NSExtensionActivationRule"])
        let rule = try #require(attributes["NSExtensionActivationRule"] as? String, "a predicate string, not a dictionary")
        #expect(!rule.contains("TRUEPREDICATE"), "the App Store rejects it")
        #expect(rule.contains("\"" + ShareLinkChoice.urlType + "\""))
        #expect(rule.contains("\"" + ShareLinkChoice.fileURLType + "\""))
        #expect(!rule.contains("\n"))
    }

    @Test func principalClassExists() throws {
        let files = swiftFiles(under: "iOS/Share")
        let controller = try #require(files.first { $0.lastPathComponent == "ShareViewController.swift" })
        #expect(try String(contentsOf: controller, encoding: .utf8)
            .contains("final class ShareViewController: UIViewController"))
    }

    // MARK: Name, project, groups

    @Test func displayNameIsSetOnceForTheProject() throws {
        let text = try text("project.yml")
        let lines = text.components(separatedBy: "\n")
        let hits = lines.enumerated().filter { $0.element.contains("INFOPLIST_KEY_CFBundleDisplayName") }
        #expect(hits.count == 1, "no target sets its own name")
        let hit = try #require(hits.first)
        #expect(hit.element == "    INFOPLIST_KEY_CFBundleDisplayName: \(AppName.display)", "project level, the app's name")
        let targets = try #require(lines.firstIndex { $0 == "targets:" })
        #expect(hit.offset < targets)
        for file in ["iOS/Support/Info.plist", "iOS/Support/EarshotShare-Info.plist"] {
            #expect(try plist(file)["CFBundleDisplayName"] == nil, Comment(rawValue: file))
        }
    }

    @Test func projectWiresTheExtension() throws {
        let share = try block("EarshotShare")
        #expect(has(share, "type: app-extension"))
        #expect(has(share, "platform: iOS"))
        #expect(has(share, "PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share"))
        #expect(has(share, "CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotShare.entitlements"))
        #expect(has(share, "INFOPLIST_FILE: iOS/Support/EarshotShare-Info.plist"))
        #expect(has(share, "SKIP_INSTALL: YES"))
        #expect(has(share, "APPLICATION_EXTENSION_API_ONLY: YES"))
        #expect(has(share, "TARGETED_DEVICE_FAMILY: \"1\""))
        #expect(has(share, "- iOS/Share"))
        #expect(has(share, "- iOS/Common"))
        #expect(!share.contains { $0.contains("iOS/App") }, "the extension holds none of the app's sources")
        #expect(!share.contains { $0.contains("Shared/Sources/") && !(
            $0.contains("KeychainItem.swift") || $0.contains("URLSessionTransport.swift")
                || $0.contains("OSLogSink.swift") || $0.contains("DeviceFileProtection.swift")) })
        #expect(has(share, "- package: EarshotCore"))
        let app = try block("EarshotiOS")
        #expect(has(app, "sources: [iOS/App, iOS/Common, Shared/Sources]"))
        #expect(has(app, "- target: EarshotShare"))
        #expect(has(app, "embed: true"))
        #expect(has(app, "CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotiOS.entitlements"))
        #expect(!(try block("EarshotMac")).contains { $0.contains("EarshotShare") }, "the Mac has no share extension")
    }

    @Test func appGroupKeyMatchesTheEntitlement() throws {
        let entitlements = try plist("iOS/Support/EarshotiOS.entitlements")
        let group = try #require((entitlements["com.apple.security.application-groups"] as? [String])?.first)
        #expect(group == "group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios")
        for file in ["iOS/Support/Info.plist", "iOS/Support/EarshotShare-Info.plist"] {
            #expect(try plist(file)["EarshotAppGroup"] as? String == group, Comment(rawValue: file))
        }
    }

    @Test func infoPlistsLieOutsideEverySourceFolder() throws {
        // A plist inside a sources folder is copied as a resource, and Xcode then has two
        // commands producing Info.plist.
        for folder in ["iOS/Share", "iOS/Common", "iOS/App"] {
            let base = apps.appendingPathComponent(folder)
            let names = (FileManager.default.enumerator(atPath: base.path)?.allObjects as? [String]) ?? []
            #expect(!names.contains { $0.hasSuffix("Info.plist") || $0.hasSuffix(".entitlements") }, Comment(rawValue: folder))
        }
    }

    // MARK: Manifest

    @Test func privacyManifestIsMinimal() throws {
        let manifest = try plist("iOS/Share/PrivacyInfo.xcprivacy")
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect((manifest["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
        let types = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        #expect(types.count == 1)
        let entry = try #require(types.first)
        #expect(entry["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryFileTimestamp")
        #expect(entry["NSPrivacyAccessedAPITypeReasons"] as? [String] == ["C617.1"])
        #expect(Set(manifest.keys) == ["NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes",
                                       "NSPrivacyAccessedAPITypes"])
    }

    // MARK: What the extension may not do

    @Test func extensionDoesNothingElse() throws {
        let files = swiftFiles(under: "iOS/Share") + swiftFiles(under: "iOS/Common")
        #expect(files.count >= 4)
        let words = ["submitLink(", "requireLinks", "JobRunner", "UIApplication", "BackgroundTaskBox",
                     "background(withIdentifier", "UIPasteboard", "whoami", "UserDefaults", "iCloud"]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for word in words {
                #expect(!source.contains(word), Comment(rawValue: "\(file.lastPathComponent) holds \(word)"))
            }
            #expect(!source.contains("Text(\""), Comment(rawValue: "\(file.lastPathComponent) holds literal text"))
            #expect(!source.contains("Button(\""), Comment(rawValue: "\(file.lastPathComponent) holds a literal button"))
            #expect(!source.contains("\u{2014}"))
        }
    }
}
