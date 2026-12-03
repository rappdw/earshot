import Foundation
import Testing
@testable import EarshotiOS

/// The record panel's Business / Personal selector, through the real model.
@Suite(.serialized) @MainActor struct ContextSelectorTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-context-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func folders(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("2") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func contextField(of folder: URL) throws -> String? {
        let data = try Data(contentsOf: folder.appendingPathComponent("meeting.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return json["context"] as? String
    }

    private func record(_ model: RecorderModel, seconds: Double = 1) async {
        await model.startTapped()
        model.deliverForTesting(seconds: seconds)
        await model.stopTapped()
    }

    private func model(_ root: URL, defaultContext: String?) -> RecorderModel {
        RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted",
                                 defaultContext: defaultContext)
    }

    @Test func startsOnSettingsDefault() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(model(root, defaultContext: "personal").contextName == "personal")
        #expect(model(root, defaultContext: "business").contextName == "business")
        #expect(model(root, defaultContext: nil).contextName == "business")
    }

    @Test func choicesAreBusinessThenPersonal() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let items = model(root, defaultContext: nil).contextChoices
        #expect(items.map(\.id) == ["business", "personal"])
        #expect(items.map(\.title) == ["Business", "Personal"])
    }

    @Test func untouchedFollowsSettings() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = model(root, defaultContext: "business")
        model.setDefaultContextForTesting("personal")
        model.refreshContext()
        #expect(model.contextName == "personal")
        model.chooseContext(named: "business")
        model.setDefaultContextForTesting("personal")
        model.refreshContext()
        #expect(model.contextName == "business")
        model.chooseContext(named: "moon")
        #expect(model.contextName == "business")
    }

    @Test func choiceKeptAcrossRecordings() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = model(root, defaultContext: "business")
        model.chooseContext(named: "personal")
        model.titleText = "Context test"
        await record(model)
        #expect(model.titleText == "")
        #expect(model.contextName == "personal")
        await record(model)
        #expect(model.contextName == "personal")
        let made = try folders(in: root)
        #expect(made.count == 2)
        for folder in made { #expect(try contextField(of: folder) == "personal") }
    }

    @Test func lockedWhileRecording() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = model(root, defaultContext: "business")
        await model.startTapped()
        #expect(model.phaseName == "recording")
        #expect(!model.canChooseContext)
        model.chooseContext(named: "personal")
        #expect(model.contextName == "business")
        model.setDefaultContextForTesting("personal")
        model.refreshContext()
        #expect(model.contextName == "business")
        model.pauseTapped()
        #expect(model.phaseName == "paused")
        #expect(!model.canChooseContext)
        model.chooseContext(named: "personal")
        #expect(model.contextName == "business")
        model.resumeTapped()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.canChooseContext)
        let folder = try #require(try folders(in: root).first)
        #expect(try contextField(of: folder) == "business")
    }

    @Test func rowShowsContext() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = root.appendingPathComponent("2026-01-02_030405_plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        try Data("{\"title\": \"Plain\", \"mode\": \"in-person\"}\n".utf8)
            .write(to: plain.appendingPathComponent("meeting.json"))
        let model = model(root, defaultContext: "business")
        model.chooseContext(named: "personal")
        await record(model)
        let recorded = try #require(try folders(in: root).last)
        #expect(model.rowForTesting(folderName: recorded.lastPathComponent)?.contextText == "Personal")
        #expect(model.rowForTesting(folderName: "2026-01-02_030405_plain")?.contextText == "")
    }
}
