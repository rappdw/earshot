import Foundation
import Testing
import EarshotCore
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// The committed activation rule (EarshotShare-Info.plist), read as a string, and on Darwin
/// evaluated with NSPredicate against every case of the table. Linux has no predicate strings
/// (swift-corelibs-foundation), so the evaluation runs in CI's macOS job.
/// It cannot show what a host app hands over or how the share sheet builds its dictionary.
private func committedRule() throws -> String {
    let apps = RepoFiles.packageRoot.deletingLastPathComponent()
    let data = try Data(contentsOf: apps.appendingPathComponent("iOS/Support/EarshotShare-Info.plist"))
    let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    let info = try #require(object as? [String: Any])
    let extensionInfo = try #require(info["NSExtension"] as? [String: Any])
    let attributes = try #require(extensionInfo["NSExtensionAttributes"] as? [String: Any])
    return try #require(attributes["NSExtensionActivationRule"] as? String, "the rule is a predicate string")
}

struct ShareActivationRuleTests {
    @Test func ruleIsANonEmptyString() throws {
        let rule = try committedRule()
        #expect(!rule.isEmpty)
        #expect(!rule.contains("TRUEPREDICATE"))
    }

#if canImport(Darwin)
    private func answer(_ rule: String, _ c: ShareItemCase) -> Bool {
        NSPredicate(format: rule).evaluate(with: ShareItemCases.dictionary(c))
    }

    @Test func utiConformsToEvaluates() {
        let predicate = NSPredicate(format: "SELF UTI-CONFORMS-TO %@", "public.url")
        #expect(predicate.evaluate(with: "public.file-url"))
        #expect(!predicate.evaluate(with: "public.jpeg"))
    }

    @Test func offeredCasesAreOffered() throws {
        let rule = try committedRule()
        let cases = ShareItemCases.all.filter(\.offered)
        #expect(!cases.isEmpty)
        for c in cases { #expect(answer(rule, c), Comment(rawValue: c.name)) }
    }

    @Test func otherCasesAreNotOffered() throws {
        let rule = try committedRule()
        let cases = ShareItemCases.all.filter { !$0.offered }
        #expect(!cases.isEmpty)
        for c in cases { #expect(!answer(rule, c), Comment(rawValue: c.name)) }
    }

    @Test func otherSchemesAreOfferedByDesign() throws {
        let rule = try committedRule()
        let cases = ShareItemCases.all.filter { $0.name.hasPrefix("limit ") }
        #expect(!cases.isEmpty)
        for c in cases {
            #expect(c.offered && c.link == nil, Comment(rawValue: c.name))
            #expect(answer(rule, c), Comment(rawValue: c.name))
        }
    }
#endif

#if canImport(UniformTypeIdentifiers)
    @Test func conformanceMapMatchesTheTypeDatabase() throws {
        #expect(ShareItemCases.conformsToURL.keys == ShareItemCases.conformsToFileURL.keys)
        for (id, expectedURL) in ShareItemCases.conformsToURL {
            let type = try #require(UTType(id), Comment(rawValue: id))
            #expect(type.conforms(to: .url) == expectedURL, Comment(rawValue: id))
            #expect(type.conforms(to: .fileURL) == ShareItemCases.conformsToFileURL[id], Comment(rawValue: id))
        }
    }
#endif
}
