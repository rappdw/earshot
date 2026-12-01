import Foundation
import Testing
@testable import EarshotiOS

@MainActor
private final class ExitRecorder {
    var waits: [Duration] = []
    var quits = 0
    var armedWhileWaiting: [Bool] = []
}

@Suite(.serialized) @MainActor struct DebugExitSwitchTests {
    private func makeSuite() throws -> (defaults: UserDefaults, name: String) {
        let name = "earshot.tests.\(UUID().uuidString.lowercased())"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func armedSwitchQuitsOnceAfterTheDelay() async throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let recorder = ExitRecorder()
        let exitSwitch = DebugExitSwitch.forTesting(
            defaults: defaults,
            wait: { duration in recorder.waits.append(duration) },
            quit: { recorder.quits += 1 })
        exitSwitch.isArmed = true
        #expect(defaults.string(forKey: DebugExitSwitch.key) == "on")

        await exitSwitch.uploadStarted()

        #expect(recorder.waits == [.seconds(2)])
        #expect(recorder.quits == 1)
        #expect(exitSwitch.isArmed == false)
        #expect(defaults.string(forKey: DebugExitSwitch.key) == nil)
    }

    @Test func disarmsBeforeWaiting() async throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let recorder = ExitRecorder()
        let reader = DebugExitSwitch.forTesting(defaults: defaults, wait: { _ in }, quit: {})
        let exitSwitch = DebugExitSwitch.forTesting(
            defaults: defaults,
            wait: { _ in recorder.armedWhileWaiting.append(reader.isArmed) },
            quit: { recorder.quits += 1 })
        exitSwitch.isArmed = true
        #expect(reader.isArmed)

        await exitSwitch.uploadStarted()

        #expect(recorder.armedWhileWaiting == [false])
        #expect(recorder.quits == 1)
    }

    @Test func unarmedSwitchNeverQuits() async throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let recorder = ExitRecorder()
        let exitSwitch = DebugExitSwitch.forTesting(
            defaults: defaults,
            wait: { duration in recorder.waits.append(duration) },
            quit: { recorder.quits += 1 })

        await exitSwitch.uploadStarted()

        #expect(recorder.waits.isEmpty)
        #expect(recorder.quits == 0)
    }

    @Test func secondUploadDoesNotQuit() async throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let recorder = ExitRecorder()
        let exitSwitch = DebugExitSwitch.forTesting(
            defaults: defaults,
            wait: { duration in recorder.waits.append(duration) },
            quit: { recorder.quits += 1 })
        exitSwitch.isArmed = true

        await exitSwitch.uploadStarted()
        await exitSwitch.uploadStarted()

        #expect(recorder.quits == 1)
        #expect(recorder.waits.count == 1)
    }
}
