import Foundation
import Testing
@testable import EarshotMac

/// The whole path with real files: record, stop, encode, deliver. Capture is a
/// synthetic input; everything after it is the app's own code. The tests await
/// the model's methods, each of which returns after its work is done.
@MainActor @Suite(.serialized) struct RecorderWiringTests {
    private struct Folders {
        let base: URL
        let staging: URL
        let root: URL

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-wiring-\(UUID().uuidString)", isDirectory: true)
            staging = base.appendingPathComponent("Staging", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }

        /// The one meeting folder under `<root>/<context>`.
        func delivered(in context: String) throws -> URL {
            let parent = root.appendingPathComponent(context, isDirectory: true)
            let found = names(parent)
            try #require(found.count == 1)
            return parent.appendingPathComponent(found[0], isDirectory: true)
        }

        /// meeting.json as a dictionary.
        func record(in folder: URL) throws -> [String: Any] {
            let data = try Data(contentsOf: folder.appendingPathComponent("meeting.json"))
            let object = try JSONSerialization.jsonObject(with: data)
            return try #require(object as? [String: Any])
        }

        /// What is waiting in staging: every folder under the destination folders.
        func stagedFolders() -> [String] {
            var out: [String] = []
            for destination in ["business", "personal", "root"] {
                let parent = staging.appendingPathComponent(destination, isDirectory: true)
                out.append(contentsOf: names(parent).map { "\(destination)/\($0)" })
            }
            return out
        }
    }

    private func expectFLAC(_ url: URL, seconds: Double) throws {
        let contents = try AudioFileReader.read(url)
        #expect(contents.formatName == "flac")
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
        #expect(abs(Double(contents.samples.count) - seconds * 16_000) <= 1_600)
    }

    @Test func callRecordingLandsInContextFolder() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "personal")
        #expect(!model.canStart)
        await model.launch()
        #expect(model.canStart)
        #expect(model.symbolNameForTesting == "waveform")
        model.setFormForTesting(mode: "call", title: "Weekly sync", context: "business")
        await model.startTapped()
        #expect(model.activityName == "recording")
        #expect(model.symbolNameForTesting == "record.circle.fill")
        model.pushForTesting(seconds: 2)
        await model.stopTapped()
        #expect(model.activityName == "idle")
        #expect(model.symbolNameForTesting == "waveform")

        let folder = try folders.delivered(in: "business")
        #expect(folder.lastPathComponent.hasSuffix("_weekly-sync"))
        #expect(folders.names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
        try expectFLAC(folder.appendingPathComponent("near_me.flac"), seconds: 2)
        try expectFLAC(folder.appendingPathComponent("far_remote.flac"), seconds: 2)
        let record = try folders.record(in: folder)
        #expect(record["mode"] as? String == "call")
        #expect(record["profile"] as? String == "mac")
        #expect(record["stop_reason"] as? String == "manual")
        #expect(record["far_device"] as? String == "System audio")
        #expect(record["near_device"] as? String == "Test Microphone")
        let files = try #require(record["files"] as? [String: Any])
        #expect(files["near_me"] as? String == "near_me.flac")
        #expect(files["far_remote"] as? String == "far_remote.flac")
        #expect(folders.stagedFolders().isEmpty)
        #expect(model.waitingCount == 0)
        #expect(model.noticeText == nil)
        // The form is ready for the next recording: title cleared.
        #expect(model.formTitleForTesting.isEmpty)
    }

    @Test func inPersonRecordingHasFarOnly() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        model.setFormForTesting(mode: "in-person", title: "Coffee", context: "personal")
        await model.startTapped()
        model.pushForTesting(seconds: 2)
        await model.stopTapped()

        let folder = try folders.delivered(in: "personal")
        #expect(folders.names(folder) == ["far_remote.flac", "meeting.json"])
        try expectFLAC(folder.appendingPathComponent("far_remote.flac"), seconds: 2)
        let record = try folders.record(in: folder)
        #expect(record["mode"] as? String == "in-person")
        let files = try #require(record["files"] as? [String: Any])
        #expect(files["far_remote"] as? String == "far_remote.flac")
        #expect(files["near_me"] is NSNull)
        #expect(folders.stagedFolders().isEmpty)
    }

    @Test func meetingsFolderItselfIsADestination() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: nil)
        await model.launch()
        model.setFormForTesting(mode: "in-person", title: "", context: nil)
        await model.startTapped()
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        let top = folders.names(folders.root)
        #expect(top.count == 1)
        #expect(folders.names(folders.root.appendingPathComponent(top[0])).contains("far_remote.flac"))
    }

    @Test func refusedStartShowsItsMessageAndLeavesNothing() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        model.failNextStartForTesting(microphoneName: "USB Camera")
        await model.startTapped()
        #expect(model.activityName == "idle")
        #expect(model.startErrorText == "The microphone \"USB Camera\" is not connected. Connect it, or choose another one in SoundMargin's Settings. Nothing was recorded.")
        #expect(folders.stagedFolders().isEmpty)
        #expect(model.startFailureTitlesForTesting == ["Recording did not start"])
        #expect(model.startFailureMessagesForTesting == ["The microphone \"USB Camera\" is not connected. Connect it, or choose another one in SoundMargin's Settings. Nothing was recorded."])
        // The next start works and clears the message.
        await model.startTapped()
        #expect(model.activityName == "recording")
        #expect(model.startErrorText == nil)
        #expect(model.startFailureTitlesForTesting.count == 1)
        #expect(model.startFailureMessagesForTesting.count == 1)
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }

    @Test func recordClickBeginsAStartOnlyWhenItCan() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        #expect(!model.recordTapped())
        #expect(model.activityName == "idle")
        await model.launch()
        #expect(model.recordTapped())
        #expect(!model.recordTapped())
        await model.settleStartForTesting()
        #expect(model.activityName == "recording")
        #expect(!model.recordTapped())
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }

    @Test func deniedMicrophoneShowsTheAlert() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        model.denyMicrophoneForTesting()
        await model.startTapped()
        let text = "SoundMargin is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone."
        #expect(model.activityName == "idle")
        #expect(model.startErrorText == text)
        #expect(model.startFailureMessagesForTesting == [text])
        #expect(folders.stagedFolders().isEmpty)
    }

    @Test func startedRecordingShowsNoAlert() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        await model.startTapped()
        #expect(model.activityName == "recording")
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
        #expect(model.startFailureMessagesForTesting.isEmpty)
    }

    @Test func quitSavesAndDelivers() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        model.setFormForTesting(mode: "call", title: "Quit test", context: "business")
        await model.startTapped()
        model.pushForTesting(seconds: 2)
        await model.prepareForQuit()
        #expect(model.activityName == "idle")
        let folder = try folders.delivered(in: "business")
        try expectFLAC(folder.appendingPathComponent("near_me.flac"), seconds: 2)
        try expectFLAC(folder.appendingPathComponent("far_remote.flac"), seconds: 2)
        let record = try folders.record(in: folder)
        #expect(record["stop_reason"] as? String == "interrupted")
        #expect(folders.stagedFolders().isEmpty)
    }

    @Test func relaunchRecoversAbandonedRecording() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        var first: MacRecorderModel? = MacRecorderModel.forTesting(
            staging: folders.staging, meetingsRoot: folders.root, defaultContext: "business")
        await first?.launch()
        first?.setFormForTesting(mode: "call", title: "Crash test", context: "business")
        await first?.startTapped()
        first?.pushForTesting(seconds: 2)
        first?.abandonForTesting()
        first = nil
        // Nothing reaches the meetings folder until the next launch.
        #expect(folders.names(folders.root.appendingPathComponent("business")).isEmpty)

        let second = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                 defaultContext: "business")
        await second.launch()
        #expect(second.noticeText == "A recording that was cut short when SoundMargin closed has been saved.")
        let folder = try folders.delivered(in: "business")
        #expect(folders.names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
        let record = try folders.record(in: folder)
        #expect(record["stop_reason"] as? String == "interrupted")
        // About 2 s was on disk; the resampler's last few milliseconds were not.
        try expectFLAC(folder.appendingPathComponent("near_me.flac"), seconds: 2)
        try expectFLAC(folder.appendingPathComponent("far_remote.flac"), seconds: 2)
        #expect(folders.stagedFolders().isEmpty)
    }

    @Test func lostFolderKeepsRecordingInStaging() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: nil,
                                                defaultContext: "business")
        await model.launch()
        model.setFormForTesting(mode: "call", title: "Waiting", context: "business")
        await model.startTapped()
        model.pushForTesting(seconds: 2)
        await model.stopTapped()

        let staged = folders.stagedFolders()
        #expect(staged.count == 1)
        if let name = staged.first {
            let folder = folders.staging.appendingPathComponent(name, isDirectory: true)
            #expect(folders.names(folder) == ["far_remote.flac", "meeting.json", "near_me.flac"])
            try expectFLAC(folder.appendingPathComponent("near_me.flac"), seconds: 2)
        }
        #expect(model.waitingCount == 1)
        #expect(model.folderUnavailable)
        #expect(model.noticeText == "SoundMargin cannot find the meetings folder. Your recording is kept in SoundMargin until you choose the folder again.")
        #expect(folders.names(folders.root).isEmpty)
    }

    @Test func chosenFolderDeliversWaitingRecording() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: nil,
                                                defaultContext: "business")
        await model.launch()
        model.setFormForTesting(mode: "call", title: "Waiting", context: "business")
        await model.startTapped()
        model.pushForTesting(seconds: 2)
        await model.stopTapped()
        #expect(model.waitingCount == 1)

        model.setMeetingsRootForTesting(folders.root)
        await model.deliverPass()
        #expect(model.waitingCount == 0)
        #expect(!model.folderUnavailable)
        #expect(model.noticeText == nil)
        let folder = try folders.delivered(in: "business")
        try expectFLAC(folder.appendingPathComponent("far_remote.flac"), seconds: 2)
        #expect(folders.stagedFolders().isEmpty)
    }

    @Test func startCallsWillStartHook() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let model = MacRecorderModel.forTesting(staging: folders.staging, meetingsRoot: folders.root,
                                                defaultContext: "business")
        await model.launch()
        var calls = 0
        var activityAtCall = ""
        model.onWillStartRecording = {
            calls += 1
            activityAtCall = model.activityName
        }
        model.setFormForTesting(mode: "in-person", title: "Hook", context: "business")
        await model.startTapped()
        #expect(calls == 1)
        #expect(activityAtCall == "idle")
        #expect(model.activityName == "recording")
        // A tap that cannot start does not call it.
        await model.startTapped()
        #expect(calls == 1)
        model.pushForTesting(seconds: 1)
        await model.stopTapped()
    }
}
