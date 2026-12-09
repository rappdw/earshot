import Foundation
import Testing
@testable import EarshotMac

/// The end-of-call question (step 24t), through the real model with the
/// synthetic capture input and a test clock. Time moves only when a test says
/// so; looks run only when a test starts them. No audio hardware is involved.
@MainActor @Suite(.serialized) struct RecorderCallEndTests {
    private static let line = "The call seems to have ended. Stop the recording?"
    private static let stopAction = "earshot-call-end-stop"
    private static let keepAction = "earshot-call-end-keep"

    private func makeModel(mode: String = "call") async throws -> (MacRecorderModel, URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-callend-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = MacRecorderModel.forTesting(
            staging: base.appendingPathComponent("Staging", isDirectory: true), meetingsRoot: root,
            defaultContext: "business")
        // Real time must not move the clock: the 10 s are the test's alone.
        model.freezeClockForTesting()
        await model.launch()
        model.setFormForTesting(mode: mode, title: "Weekly sync", context: "business")
        return (model, base)
    }

    /// The delivered meeting.json under <base>/Meetings/business/<the one folder>/.
    private func deliveredRecord(_ base: URL) throws -> [String: Any] {
        let parent = base.appendingPathComponent("Meetings/business", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        let folder = try #require(names.first)
        let data = try Data(contentsOf: parent.appendingPathComponent(folder)
            .appendingPathComponent("meeting.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Start, a call app takes a microphone, then it lets go (the quiet starts).
    private func callThenQuiet(_ model: MacRecorderModel) async {
        await model.startTapped()
        model.passTimeForTesting(seconds: 1)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        model.setOtherAppMicrophoneForTesting(nil)
        await model.followForTesting()
    }

    /// The whole script: the question is open at the end.
    private func callThenEnd(_ model: MacRecorderModel) async {
        await callThenQuiet(model)
        model.passTimeForTesting(seconds: 10)
        await model.followForTesting()
    }

    @Test func questionAfterCallEnds() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenQuiet(model)
        #expect(model.callEndQuestionText == nil)
        model.passTimeForTesting(seconds: 10)
        await model.followForTesting()
        #expect(model.callEndQuestionText == Self.line)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndPostedForTesting.count == 1)
        #expect(model.callEndPreparedForTesting == 1)
    }

    @Test func nineSecondsIsNotEnough() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenQuiet(model)
        model.passTimeForTesting(seconds: 9)
        await model.followForTesting()
        #expect(model.callEndQuestionText == nil)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndPostedForTesting.isEmpty)
    }

    @Test func mutedAppPlayingAsksNothing() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        model.passTimeForTesting(seconds: 1)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        model.setOtherAppMicrophoneForTesting(nil)
        model.setOtherAppPlayingForTesting(true)
        for _ in 0..<6 {
            model.passTimeForTesting(seconds: 10)
            await model.followForTesting()
            #expect(model.callEndQuestionText == nil)
        }
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndPostedForTesting.isEmpty)
    }

    @Test func notificationsOffMenuStillAsks() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        model.setNotificationsAllowedForTesting(false)
        await callThenEnd(model)
        #expect(model.callEndQuestionText == Self.line)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndPostedForTesting.isEmpty)
    }

    @Test func menuStopStopsLikeStopButton() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        await model.callEndStopTapped()
        #expect(model.activityName == "idle")
        #expect(model.callEndQuestionText == nil)
        #expect(model.callEndWithdrawalsForTesting == 1)
        let record = try deliveredRecord(base)
        #expect(record["stop_reason"] as? String == "manual")
    }

    @Test func menuKeepKeepsRecording() async throws {
        let (model, base) = try await makeModel()
        defer {
            try? FileManager.default.removeItem(at: base)
        }
        await callThenEnd(model)
        model.callEndKeepTapped()
        #expect(model.activityName == "recording")
        #expect(model.callEndQuestionText == nil)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndWithdrawalsForTesting == 1)
        model.passTimeForTesting(seconds: 30)
        await model.followForTesting()
        #expect(model.callEndQuestionText == nil)
        // A call app takes a microphone again and lets go: the question comes again.
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        model.setOtherAppMicrophoneForTesting(nil)
        await model.followForTesting()
        model.passTimeForTesting(seconds: 10)
        await model.followForTesting()
        #expect(model.callEndQuestionText == Self.line)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndPostedForTesting.count == 2)
        await model.stopTapped()
    }

    @Test func notificationStopAnswer() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        let id = try #require(model.callEndQuestionID)
        await model.notificationAnswered(actionIdentifier: Self.stopAction, questionID: id)
        #expect(model.activityName == "idle")
    }

    @Test func notificationKeepAnswer() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        let id = try #require(model.callEndQuestionID)
        await model.notificationAnswered(actionIdentifier: Self.keepAction, questionID: id)
        #expect(model.activityName == "recording")
        #expect(model.callEndQuestionText == nil)
        await model.stopTapped()
    }

    @Test func notificationDefaultActionIsNoAnswer() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        let id = try #require(model.callEndQuestionID)
        await model.notificationAnswered(
            actionIdentifier: "com.apple.UNNotificationDefaultActionIdentifier", questionID: id)
        #expect(model.activityName == "recording")
        #expect(model.callEndQuestionText == Self.line)
        await model.stopTapped()
    }

    @Test func answerAfterStopDoesNothing() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        let oldID = try #require(model.callEndQuestionID)
        await model.stopTapped()
        #expect(model.callEndWithdrawalsForTesting == 1)
        model.setFormForTesting(mode: "call", title: "Second", context: "business")
        await model.startTapped()
        model.passTimeForTesting(seconds: 1)
        #expect(model.activityName == "recording")
        await model.notificationAnswered(actionIdentifier: Self.stopAction, questionID: oldID)
        #expect(model.activityName == "recording")
        await model.stopTapped()
    }

    @Test func microphoneTakenAgainWithdraws() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        #expect(model.callEndQuestionText == Self.line)
        model.setOtherAppMicrophoneForTesting("USB Camera")
        await model.followForTesting()
        #expect(model.callEndQuestionText == nil)
        await model.settleCallEndNotificationsForTesting()
        #expect(model.callEndWithdrawalsForTesting == 1)
        await model.stopTapped()
    }

    @Test func inPersonNeverAsks() async throws {
        let (model, base) = try await makeModel(mode: "in-person")
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenEnd(model)
        #expect(model.activityName == "recording")
        #expect(model.callEndQuestionText == nil)
        #expect(model.activityReadsForTesting == 0)
        await model.stopTapped()
    }

    @Test func pollTickWatchesEveryFourthTick() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await model.startTapped()
        model.passTimeForTesting(seconds: 1)
        for tick in 1...3 {
            await model.pollTickForTesting(tick)
            #expect(model.activityReadsForTesting == 0)
        }
        await model.pollTickForTesting(4)
        #expect(model.activityReadsForTesting == 1)
        await model.stopTapped()
    }

    @Test func watchStopsWhenRecordingStops() async throws {
        let (model, base) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: base) }
        await callThenQuiet(model)
        await model.stopTapped()
        let reads = model.activityReadsForTesting
        await model.followForTesting()
        #expect(model.activityReadsForTesting == reads)
        #expect(model.followTask == nil)
    }
}
