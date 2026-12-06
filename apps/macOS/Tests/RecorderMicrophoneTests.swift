import Foundation
import Testing
@testable import EarshotMac

/// The microphone notice, the silence warning and the menu's microphone line,
/// through the real model with a synthetic capture input.
@MainActor @Suite(.serialized) struct RecorderMicrophoneTests {
    private func makeModel() async throws -> (MacRecorderModel, URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-microphone-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = MacRecorderModel.forTesting(
            staging: base.appendingPathComponent("Staging", isDirectory: true), meetingsRoot: root,
            defaultContext: "business")
        await model.launch()
        model.setFormForTesting(mode: "call", title: "Weekly sync", context: "business")
        return (model, base)
    }

    @Test func noticeShowsWhileRecordingAndClearsAfterStop() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(noCallMicrophone: "MacBook Air Microphone")
        await model.startTapped()
        #expect(model.microphoneNoticeText == "No call microphone found; recording MacBook Air Microphone.")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.microphoneNoticeText == nil)
    }

    @Test func severalNoticeShows() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(severalInUse: "USB Camera")
        await model.startTapped()
        #expect(model.microphoneNoticeText == "More than one microphone is in use; recording USB Camera.")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }

    @Test func noNoticeWithoutOne() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        #expect(model.microphoneNoticeText == nil)
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }

    @Test func silenceWarningShowsAndClears() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        model.pushForTesting(seconds: 31, silentNear: true)
        model.pollForTesting()
        #expect(model.silenceWarningText?.hasPrefix("Test Microphone has sent no sound for 30 seconds") == true)
        #expect(model.activityName == "recording")
        model.pushForTesting(seconds: 1)
        model.pollForTesting()
        #expect(model.silenceWarningText == nil)
        await model.stopTapped()
        #expect(model.activityName == "idle")
    }

    @Test func inPersonSilenceDoesNotWarn() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setFormForTesting(mode: "in-person", title: "Room", context: "business")
        await model.startTapped()
        model.pushForTesting(seconds: 31, silentNear: true)
        model.pollForTesting()
        #expect(model.silenceWarningText == nil)
        await model.stopTapped()
    }

    @Test func summaryFollowsMode() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.menuOpened()
        model.setFormForTesting(mode: "call", title: "A", context: "business")
        #expect(model.microphoneSummary == "Automatic (the call's microphone)")
        model.setFormForTesting(mode: "in-person", title: "A", context: "business")
        #expect(model.microphoneSummary == "System default (none)")
    }
}
