import Foundation
import Testing
@testable import EarshotMac

/// Following the call's microphone after Start (step 24w), through the real
/// model with the synthetic capture input. No audio hardware is involved.
@MainActor @Suite(.serialized) struct RecorderMicrophoneFollowTests {
    private func makeModel(explicitMicrophone: String? = nil) async throws -> (MacRecorderModel, URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-follow-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = MacRecorderModel.forTesting(
            staging: base.appendingPathComponent("Staging", isDirectory: true), meetingsRoot: root,
            defaultContext: "business")
        if let explicitMicrophone { model.setMicrophoneChoiceForTesting(deviceName: explicitMicrophone) }
        await model.launch()
        model.setFormForTesting(mode: "call", title: "Weekly sync", context: "business")
        return (model, base)
    }

    @Test func automaticSwitchShowsMovedLine() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(noCallMicrophone: "Test Microphone")
        await model.startTapped()
        #expect(model.microphoneNoticeText == "No call microphone found; recording Test Microphone.")
        model.pushForTesting(seconds: 1)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        #expect(model.microphoneNoticeText == "The recording moved to USB Camera, the microphone the call is using.")
        #expect(model.activityName == "recording")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.activityName == "idle")
        #expect(model.microphoneNoticeText == nil)
    }

    @Test func nothingHappensWhenNoOtherAppUsesAMicrophone() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(noCallMicrophone: "Test Microphone")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.followForTesting()
        #expect(model.microphoneNoticeText == "No call microphone found; recording Test Microphone.")
        await model.stopTapped()
    }

    @Test func explicitOfferButtonSwitchesAndKeepsSetting() async throws {
        let (model, base) = try await makeModel(explicitMicrophone: "Test Microphone")
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        model.pushForTesting(seconds: 31, silentNear: true)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        // An explicit choice is not moved on its own; it is offered.
        #expect(model.microphoneNoticeText == nil)
        #expect(model.microphoneOfferName == "USB Camera")
        #expect(model.silenceWarningText?.contains("Another app is using USB Camera.") == true)
        await model.useOfferedMicrophone()
        #expect(model.microphoneNoticeText == "The recording moved to USB Camera, the microphone the call is using.")
        #expect(model.microphoneOfferName == nil)
        #expect(model.silenceWarningText == nil)
        #expect(model.storedMicrophoneNameForTesting == "Test Microphone")
        await model.stopTapped()
        #expect(model.microphoneOfferName == nil)
    }

    @Test func silenceNotificationPostedOnce() async throws {
        let (model, base) = try await makeModel(explicitMicrophone: "Test Microphone")
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        model.pushForTesting(seconds: 31, silentNear: true)
        model.pollForTesting()
        await model.settleSilenceNotificationForTesting()
        // No look yet, so nothing is posted.
        #expect(model.silenceNotificationsForTesting.isEmpty)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        model.pollForTesting()
        await model.settleSilenceNotificationForTesting()
        #expect(model.silenceNotificationsForTesting == [
            "Test Microphone has sent no sound for 30 seconds. Another app is using USB Camera. Open SoundMargin in the menu bar to switch to it."])
        model.pollForTesting()
        await model.followForTesting()
        await model.settleSilenceNotificationForTesting()
        #expect(model.silenceNotificationsForTesting.count == 1)
        await model.stopTapped()
    }

    @Test func failedSwitchShowsCouldNotSwitchAndKeepsRecording() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(noCallMicrophone: "Test Microphone")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        model.failNextSwitchForTesting()
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        #expect(model.microphoneNoticeText == "SoundMargin could not switch to USB Camera; still recording Test Microphone.")
        #expect(model.activityName == "recording")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.activityName == "idle")
    }

    @Test func followAfterStopDoesNothing() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNextMicrophoneNoticeForTesting(noCallMicrophone: "Test Microphone")
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        #expect(model.microphoneNoticeText == nil)
        #expect(model.followTask == nil)
    }
}
