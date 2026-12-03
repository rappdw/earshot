import Foundation
import Testing
@testable import EarshotMac

/// The Mac's "Save to" choice through the real model: sticky after Stop,
/// locked while recording, and routing the recording.
@MainActor @Suite(.serialized) struct RecorderContextTests {
    private struct Folders {
        let base: URL
        let staging: URL
        let root: URL

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-context-\(UUID().uuidString)", isDirectory: true)
            staging = base.appendingPathComponent("Staging", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }

        func count(in context: String) -> Int {
            names(root.appendingPathComponent(context, isDirectory: true)).count
        }
    }

    private func makeModel(_ folders: Folders, defaultContext: String?) async -> MacRecorderModel {
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: defaultContext)
        await model.launch()
        return model
    }

    @Test func startsOnSettingsDefault() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let personal = await makeModel(folders, defaultContext: "personal")
        #expect(personal.destinationNameForTesting == "personal")
        let none = await makeModel(folders, defaultContext: nil)
        #expect(none.destinationNameForTesting == "root")
    }

    @Test func untouchedFollowsSettingsAtMenuOpen() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = await makeModel(folders, defaultContext: "business")
        model.setDefaultContextForTesting("personal")
        model.menuOpened()
        #expect(model.destinationNameForTesting == "personal")
        model.setDefaultContextForTesting(nil)
        model.menuOpened()
        #expect(model.destinationNameForTesting == "root")
        // Recording with the form untouched leaves it untouched.
        model.setDefaultContextForTesting("business")
        model.menuOpened()
        model.setTitleForTesting("Untouched")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        model.setDefaultContextForTesting("personal")
        model.menuOpened()
        #expect(model.destinationNameForTesting == "personal")
    }

    @Test func choiceKeptAcrossRecordings() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = await makeModel(folders, defaultContext: "business")
        #expect(model.chooseDestinationForTesting("personal"))
        model.setTitleForTesting("One")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.destinationNameForTesting == "personal")
        #expect(model.formTitleForTesting.isEmpty)
        model.setTitleForTesting("Two")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(folders.count(in: "personal") == 2)
        #expect(folders.count(in: "business") == 0)
        #expect(model.destinationNameForTesting == "personal")
        #expect(model.formTitleForTesting.isEmpty)
        // The settings no longer move a chosen destination.
        model.setDefaultContextForTesting("business")
        model.menuOpened()
        #expect(model.destinationNameForTesting == "personal")
    }

    @Test func meetingsFolderChoiceKeptAcrossRecordings() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = await makeModel(folders, defaultContext: "business")
        #expect(model.chooseDestinationForTesting("root"))
        for title in ["One", "Two"] {
            model.setTitleForTesting(title)
            await model.startTapped()
            model.pushForTesting(seconds: 1)
            await model.stopTapped()
        }
        let top = folders.names(folders.root)
        #expect(top.count == 2)
        #expect(!top.contains("business"))
        #expect(folders.count(in: "business") == 0)
        #expect(model.destinationNameForTesting == "root")
    }

    @Test func lockedWhileRecording() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = await makeModel(folders, defaultContext: "business")
        model.setTitleForTesting("Locked")
        await model.startTapped()
        #expect(model.activityName == "recording")
        #expect(!model.canChooseDestination)
        #expect(!model.chooseDestinationForTesting("personal"))
        model.setDefaultContextForTesting("personal")
        model.menuOpened()
        #expect(model.destinationNameForTesting == "business")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(folders.count(in: "business") == 1)
        #expect(folders.count(in: "personal") == 0)
        #expect(model.canChooseDestination)
    }
}
