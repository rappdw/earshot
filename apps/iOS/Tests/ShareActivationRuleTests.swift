import Foundation
import Testing

/// The activation rule as built into the embedded extension, evaluated with NSPredicate
/// against a short table in the share sheet's dictionary shape (step 24y). The table repeats
/// part of EarshotCore's, since app tests do not import EarshotCore. It cannot show what a
/// host app hands over.
private struct RuleRow: Sendable {
    let name: String
    let items: [[[String]]]   // extension items, each a list of attachments' type identifiers
    let offered: Bool

    var dictionary: [String: Any] {
        ["extensionItems": items.map { item in
            ["attachments": item.map { ["registeredTypeIdentifiers": $0] }]
        }]
    }
}

private let ruleRows: [RuleRow] = [
    RuleRow(name: "one link", items: [[["public.url"]]], offered: true),
    RuleRow(name: "link and image in one item", items: [[["public.url"], ["public.png"]]], offered: true),
    RuleRow(name: "image then link in two items", items: [[["public.png"]], [["public.url"]]], offered: true),
    RuleRow(name: "link and text", items: [[["public.url"], ["public.plain-text"]]], offered: true),
    RuleRow(name: "photo", items: [[["public.jpeg"]]], offered: false),
    RuleRow(name: "file", items: [[["com.adobe.pdf", "public.file-url"]]], offered: false),
    RuleRow(name: "text", items: [[["public.plain-text"]]], offered: false),
    RuleRow(name: "two links in one item", items: [[["public.url"], ["public.url"]]], offered: false),
    RuleRow(name: "two links in two items", items: [[["public.url"]], [["public.url"]]], offered: false),
]

private func embeddedRule() throws -> String {
    let plugIns = try #require(Bundle.main.builtInPlugInsURL, "the app has a PlugIns folder")
    let url = plugIns.appendingPathComponent("EarshotShare.appex", isDirectory: true)
    let bundle = try #require(Bundle(url: url), "EarshotShare.appex is embedded")
    let info = try #require(bundle.infoDictionary)
    let extensionInfo = try #require(info["NSExtension"] as? [String: Any])
    let attributes = try #require(extensionInfo["NSExtensionAttributes"] as? [String: Any])
    return try #require(attributes["NSExtensionActivationRule"] as? String)
}

struct ShareActivationRuleTests {
    @Test func embeddedRuleAnswersTheTable() throws {
        let rule = try embeddedRule()
        let predicate = NSPredicate(format: rule)
        for row in ruleRows {
            #expect(predicate.evaluate(with: row.dictionary) == row.offered, Comment(rawValue: row.name))
        }
    }
}
