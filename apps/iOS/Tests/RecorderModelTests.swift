import Foundation
import Testing
@testable import EarshotiOS

#if targetEnvironment(simulator)
private let runsInSimulator = true
#else
private let runsInSimulator = false
#endif
private let simulatorReason =
    "the simulator neither sets nor reports data protection classes (swift-foundation skips "
    + ".protectionKey under targetEnvironment(simulator)); run this on a device"

@Suite(.serialized) @MainActor struct RecorderModelTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func folders(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("2") }
    }

    private func record(of folder: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appendingPathComponent("meeting.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func recordsInPersonMeetingAsFLAC() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Weekly sync"
        await model.startTapped()
        #expect(model.phaseName == "recording")
        model.deliverForTesting(seconds: 2)
        await model.stopTapped()
        #expect(model.phaseName == "idle")

        let made = try folders(in: root)
        let folder = try #require(made.first)
        #expect(made.count == 1)
        #expect(folder.lastPathComponent.hasSuffix("_weekly-sync"))
        let json = try record(of: folder)
        #expect(json["mode"] as? String == "in-person")
        #expect(json["stop_reason"] as? String == "manual")
        #expect(json["duration_sec"] as? Int == 2)
        let files = try #require(json["files"] as? [String: Any])
        #expect(files["far_remote"] as? String == "far_remote.flac")

        let flac = folder.appendingPathComponent("far_remote.flac")
        let contents = try AudioFileReader.read(flac)
        #expect(contents.formatName == "flac")
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
        #expect(abs(contents.samples.count - 32_000) <= 1_600)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("far_remote.wav").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(".earshot-recording").path))
        #expect(try DeviceFileProtection.isExcludedFromBackup(folder))
        #expect(try DeviceFileProtection.isExcludedFromBackup(root))
        #expect(model.rows.count == 1)
        #expect(model.rows.first?.statusText == "")
    }

    @Test func stopEmptiesTitleAndSavesIt() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Weekly sync"
        model.titleEdited()
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.titleText == "")
        let folder = try #require(try folders(in: root).first)
        #expect(try record(of: folder)["title"] as? String == "Weekly sync")
    }

    @Test func titleTypedDuringRecordingIsSaved() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = ""
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        model.titleText = "Typed later"
        model.titleEdited()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.titleText == "")
        let folder = try #require(try folders(in: root).first)
        #expect(try record(of: folder)["title"] as? String == "Typed later")
    }

    @Test func stopWhenIdleKeepsTitle() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Next"
        await model.stopTapped()
        #expect(model.titleText == "Next")
    }

    @Test func discardedRecordingEmptiesTitle() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Nothing"
        model.titleEdited()
        await model.startTapped()
        await model.stopTapped()
        #expect(model.titleText == "")
        #expect(try folders(in: root).isEmpty)
    }

    @Test func nextRecordingStartsUntitled() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Weekly sync"
        model.titleEdited()
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        let made = try folders(in: root)
        #expect(made.count == 2)
        let untitled = try made.filter { try record(of: $0)["title"] as? String == "" }
        #expect(untitled.count == 1)
        #expect(!(untitled.first?.lastPathComponent.contains("weekly-sync") ?? true))
    }

    @Test func deniedMicrophoneShowsSettingsHint() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "denied")
        await model.startTapped()
        #expect(model.microphoneDenied)
        #expect(model.startErrorText?.contains("Open Settings") == true)
        #expect(model.phaseName == "idle")
        #expect(try folders(in: root).isEmpty)
    }

    @Test func lowStorageRefusesStart() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 150_000_000, permission: "granted")
        await model.startTapped()
        #expect(model.startErrorText?.contains("200 MB") == true)
        #expect(!model.microphoneDenied)
        #expect(try folders(in: root).isEmpty)
    }

    @Test(.disabled(if: runsInSimulator, Comment(rawValue: simulatorReason)))
    func recordingFolderIsProtectedUntilFirstUnlock() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        model.titleText = "Protected"
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        let folder = try #require(try folders(in: root).first)
        #expect(try DeviceFileProtection.protection(of: folder) == .completeUntilFirstUserAuthentication)
        #expect(try DeviceFileProtection.protection(of: folder.appendingPathComponent("far_remote.flac"))
                == .completeUntilFirstUserAuthentication)
        #expect(try DeviceFileProtection.protection(of: folder.appendingPathComponent("meeting.json"))
                == .completeUntilFirstUserAuthentication)
    }

    private func expectPanel(_ model: RecorderModel, _ titles: [String], level: Bool,
                             sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(model.panelForTesting
                == PanelSnapshot(titles: titles, enabled: titles.map { _ in true }, showsLevel: level),
                sourceLocation: sourceLocation)
    }

    @Test func panelFollowsRecorderStates() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        expectPanel(model, ["Record"], level: false)
        await model.startTapped()
        expectPanel(model, ["Pause", "Stop"], level: true)
        model.pauseTapped()
        expectPanel(model, ["Resume", "Stop"], level: true)
        model.resumeTapped()
        expectPanel(model, ["Pause", "Stop"], level: true)
        model.deliverForTesting(seconds: 1)
        await model.stopTapped()
        expectPanel(model, ["Record"], level: false)
    }

    @Test(.timeLimit(.minutes(1))) func panelWhileFinishingShowsDisabledRecord() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = EncodeGate()
        defer { gate.release() }
        let model = RecorderModel.forTesting(root: root, gate: gate)
        await model.startTapped()
        model.deliverForTesting(seconds: 1)
        let stopping = Task { await model.stopTapped() }
        var iterator = gate.started.makeAsyncIterator()
        _ = await iterator.next()
        #expect(model.isFinishing)
        #expect(model.panelForTesting == PanelSnapshot(titles: ["Record"], enabled: [false], showsLevel: false))
        gate.release()
        await stopping.value
        #expect(model.panelForTesting == PanelSnapshot(titles: ["Record"], enabled: [true], showsLevel: false))
    }
}
