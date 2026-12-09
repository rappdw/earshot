import Foundation
import Testing
import EarshotCore

struct MacRecorderCallEndTests {
    typealias E = CallEndFixtures
    private let frames = 16_000 * 40

    /// A Call recording on the system default with near audio fed, so no step
    /// 24w rule wants a look.
    private func started(mode: CaptureMode = .call) throws -> (MacRecorderHarness, MeetingFolder) {
        let h = try MacRecorderHarness()
        let folder = try h.recorder.start(h.request(mode: mode, microphone: .systemDefault))
        feed(h, mode == .call ? .near : .far)
        return (h, folder)
    }

    private func feed(_ h: MacRecorderHarness, _ channel: MeetingChannel) {
        var left = frames
        while left > 0 {
            let count = min(left, 1_600)
            h.recorder.append([Int16](repeating: 1_000, count: count), channel: channel)
            left -= count
        }
    }

    private func logged(_ h: MacRecorderHarness, _ text: String) -> Bool {
        h.logs.entries.contains { $0.message == text }
    }

    /// Holding, one quiet look, ten seconds, one quiet look.
    private func askQuestion(_ h: MacRecorderHarness) {
        h.input.scriptActivity([E.holding([200])])
        h.recorder.watchCall()
        h.input.scriptActivity([E.quiet])
        h.recorder.watchCall()
        h.clock.advance(by: 10)
        h.recorder.watchCall()
    }

    @Test func asksInACall() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        h.input.scriptActivity([E.holding([200])])
        h.recorder.watchCall()
        h.input.scriptActivity([E.quiet])
        h.recorder.watchCall()
        h.clock.advance(by: 9)
        h.recorder.watchCall()
        #expect(h.recorder.status().callEndQuestion == nil)
        h.clock.advance(by: 1)
        h.recorder.watchCall()
        let id = try #require(h.recorder.status().callEndQuestion)
        #expect(id.hasSuffix("-1"))
        #expect(logged(h, "call end asked, call apps seen 1"))
    }

    @Test func noQuestionWhenNoAppHeldAMicrophone() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        h.input.scriptActivity([E.playing([300])])
        for _ in 0..<30 {
            h.clock.advance(by: 2)
            h.recorder.watchCall()
        }
        #expect(h.input.activityReads == 30)
        #expect(h.recorder.status().callEndQuestion == nil)
    }

    @Test func inPersonNeverLooks() throws {
        let (h, _) = try started(mode: .inPerson)
        defer { h.cleanUp() }
        h.input.scriptActivity([E.holding([200])])
        for _ in 0..<10 {
            h.clock.advance(by: 5)
            h.recorder.watchCall()
        }
        #expect(h.input.activityReads == 0)
        #expect(h.recorder.status().callEndQuestion == nil)
        #expect(h.recorder.answerCallEnd(.stop, questionID: "x-1") == .ignored)
    }

    @Test func noReadAfterStop() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        let reads = h.input.activityReads
        _ = h.recorder.stop()
        h.recorder.watchCall()
        #expect(h.input.activityReads == reads)
        #expect(h.recorder.status().callEndQuestion == nil)
    }

    @Test func filesUntouchedUntilStop() throws {
        let (h, folder) = try started()
        defer { h.cleanUp() }
        let file = folder.url.appendingPathComponent(MeetingFolder.recordFileName)
        let before = try Data(contentsOf: file)
        let framesBefore = h.recorder.status().frames
        askQuestion(h)
        let id = try #require(h.recorder.status().callEndQuestion)
        #expect(try Data(contentsOf: file) == before)
        #expect(h.recorder.status().frames == framesBefore)
        #expect(h.recorder.answerCallEnd(.stop, questionID: id) == .stopRecording)
        #expect(h.recorder.status().phase == .recording)
        #expect(try Data(contentsOf: file) == before)
        #expect(h.recorder.status().frames == framesBefore)
        _ = h.recorder.stop()
        let record = try h.record(at: folder)
        #expect(record.stopReason == "manual")
    }

    @Test func keepClearsQuestion() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        let id = try #require(h.recorder.status().callEndQuestion)
        #expect(h.recorder.answerCallEnd(.keep, questionID: id) == .keptRecording)
        #expect(h.recorder.status().callEndQuestion == nil)
        #expect(logged(h, "call end answer keep"))
        #expect(h.recorder.status().phase == .recording)
    }

    @Test func answerAfterStopIgnored() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        let id = try #require(h.recorder.status().callEndQuestion)
        _ = h.recorder.stop()
        #expect(h.recorder.answerCallEnd(.stop, questionID: id) == .ignored)
        #expect(logged(h, "call end answer ignored"))
    }

    @Test func earlierRecordingsAnswerIgnored() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        let first = try #require(h.recorder.status().callEndQuestion)
        _ = h.recorder.stop()
        h.input.scriptActivity([])
        _ = try h.recorder.start(h.request(microphone: .systemDefault))
        feed(h, .near)
        askQuestion(h)
        let second = try #require(h.recorder.status().callEndQuestion)
        #expect(first != second)
        #expect(h.recorder.answerCallEnd(.stop, questionID: first) == .ignored)
        #expect(h.recorder.status().callEndQuestion == second)
        #expect(h.recorder.answerCallEnd(.stop, questionID: second) == .stopRecording)
    }

    @Test func withdrawnInStatus() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        #expect(h.recorder.status().callEndQuestion != nil)
        h.input.scriptActivity([E.holding([200])])
        h.recorder.watchCall()
        #expect(h.recorder.status().callEndQuestion == nil)
        #expect(logged(h, "call end question withdrawn"))
    }

    @Test func logLinesCarryNoNamesOrPids() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        askQuestion(h)
        h.input.scriptActivity([E.holding([201])])
        h.recorder.watchCall()
        let lines = h.logs.entries.map(\.message)
        for forbidden in ["200", "201", "USB Camera", "usb-1", "Test Microphone"] {
            #expect(!lines.contains { $0.contains(forbidden) })
        }
    }
}
