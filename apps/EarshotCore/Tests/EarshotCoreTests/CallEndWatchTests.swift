import Foundation
import Testing
import EarshotCore

struct CallEndWatchTests {
    typealias F = CallEndFixtures
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
    private func watch() -> CallEndWatch { CallEndWatch(recordingID: "r") }

    @Test func noQuestionWithoutAMicrophoneApp() {
        var w = watch()
        for s in stride(from: 0.0, through: 60.0, by: 2.0) {
            #expect(w.observe(F.playing([300]), at: at(s)) == .none)
        }
        #expect(w.seenCount == 0)
        #expect(w.openQuestionID == nil)
    }

    @Test func asksTenSecondsAfterTheLastSign() {
        var w = watch()
        #expect(w.observe(F.holding([200]), at: at(0)) == .none)
        #expect(w.observe(F.quiet, at: at(2)) == .none)
        #expect(w.observe(F.quiet, at: at(11.999)) == .none)
        #expect(w.observe(F.quiet, at: at(12)) == .asked(id: "r-1"))
        #expect(w.openQuestionID == "r-1")
    }

    @Test func quitAppCountsAsEnded() {
        var w = watch()
        _ = w.observe(F.holding([200, 201]), at: at(0))
        _ = w.observe(F.snapshot([F.process(201, input: true, output: false)]), at: at(2))
        #expect(w.observe(F.quiet, at: at(4)) == .none)
        #expect(w.observe(F.quiet, at: at(14)) == .asked(id: "r-1"))
    }

    @Test func appHeldAtStartIsWatched() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        #expect(w.observe(F.quiet, at: at(12)) == .asked(id: "r-1"))
    }

    @Test func appTakenLaterIsWatched() {
        var w = watch()
        for s in [0.0, 2, 4, 6] { #expect(w.observe(F.quiet, at: at(s)) == .none) }
        _ = w.observe(F.holding([200]), at: at(8))
        _ = w.observe(F.quiet, at: at(10))
        #expect(w.observe(F.quiet, at: at(19.9)) == .none)
        #expect(w.observe(F.quiet, at: at(20)) == .asked(id: "r-1"))
    }

    @Test func mutedKeepingMicrophoneNeverAsks() {
        var w = watch()
        for s in stride(from: 0.0, through: 120.0, by: 2.0) {
            #expect(w.observe(F.holding([200]), at: at(s)) == .none)
        }
        #expect(w.openQuestionID == nil)
    }

    @Test func mutedPlayingAudioNeverAsks() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        for s in stride(from: 2.0, through: 120.0, by: 2.0) {
            #expect(w.observe(F.playing([200]), at: at(s)) == .none)
        }
        #expect(w.openQuestionID == nil)
    }

    @Test func playingResetsQuietTime() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        #expect(w.observe(F.quiet, at: at(10)) == .none)
        #expect(w.observe(F.playing([200]), at: at(11)) == .none)
        _ = w.observe(F.quiet, at: at(12))
        #expect(w.observe(F.quiet, at: at(20.9)) == .none)
        #expect(w.observe(F.quiet, at: at(22)) == .asked(id: "r-1"))
    }

    @Test func everyWatchedAppMustBeQuiet() {
        var w = watch()
        _ = w.observe(F.holding([200, 201]), at: at(0))
        for s in stride(from: 2.0, through: 100.0, by: 2.0) {
            #expect(w.observe(F.playing([201]), at: at(s)) == .none)
        }
        _ = w.observe(F.quiet, at: at(102))
        #expect(w.observe(F.quiet, at: at(111.9)) == .none)
        #expect(w.observe(F.quiet, at: at(112)) == .asked(id: "r-1"))
    }

    @Test func unwatchedPlayerIsIgnored() {
        var w = watch()
        let held = F.process(200, input: true, output: false)
        let music = F.process(300, input: false, output: true)
        _ = w.observe(F.snapshot([held, music]), at: at(0))
        let onlyMusic = F.snapshot([music])
        _ = w.observe(onlyMusic, at: at(2))
        #expect(w.observe(onlyMusic, at: at(12)) == .asked(id: "r-1"))
        #expect(w.seenCount == 1)
    }

    @Test func ownProcessIgnored() {
        var w = watch()
        for s in stride(from: 0.0, through: 60.0, by: 2.0) {
            #expect(w.observe(F.own(holding: true), at: at(s)) == .none)
        }
        #expect(w.seenCount == 0)
        #expect(w.openQuestionID == nil)
    }

    @Test func oneQuestionAtATime() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        #expect(w.observe(F.quiet, at: at(12)) == .asked(id: "r-1"))
        for s in stride(from: 14.0, through: 80.0, by: 2.0) {
            #expect(w.observe(F.quiet, at: at(s)) == .none)
            #expect(w.openQuestionID == "r-1")
        }
    }

    @Test func microphoneTakenAgainWithdraws() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        _ = w.observe(F.quiet, at: at(12))
        #expect(w.observe(F.playing([200]), at: at(14)) == .none)
        #expect(w.openQuestionID == "r-1")
        #expect(w.observe(F.holding([200]), at: at(16)) == .withdrawn)
        #expect(w.openQuestionID == nil)
        _ = w.observe(F.quiet, at: at(18))
        #expect(w.observe(F.quiet, at: at(27.9)) == .none)
        #expect(w.observe(F.quiet, at: at(28)) == .asked(id: "r-2"))
    }

    @Test func keepWaitsForANewCall() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        _ = w.observe(F.quiet, at: at(12))
        #expect(w.answer(.keep, questionID: "r-1") == .keptRecording)
        for s in stride(from: 14.0, through: 74.0, by: 2.0) {
            #expect(w.observe(F.quiet, at: at(s)) == .none)
        }
        #expect(w.observe(F.playing([200]), at: at(76)) == .none)
        #expect(w.observe(F.quiet, at: at(100)) == .none)
        #expect(w.observe(F.holding([200]), at: at(102)) == .rearmed)
        _ = w.observe(F.quiet, at: at(104))
        #expect(w.observe(F.quiet, at: at(114)) == .asked(id: "r-2"))
    }

    @Test func answers() {
        var w = watch()
        #expect(w.answer(.stop, questionID: "r-1") == .ignored)
        #expect(w.answer(.keep, questionID: "r-1") == .ignored)
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(2))
        _ = w.observe(F.quiet, at: at(12))
        #expect(w.answer(.stop, questionID: "r-9") == .ignored)
        #expect(w.answer(.stop, questionID: "other-1") == .ignored)
        #expect(w.answer(.stop, questionID: "r-1") == .stopRecording)
        #expect(w.openQuestionID == "r-1")
        #expect(w.answer(.keep, questionID: "r-1") == .keptRecording)
        #expect(w.phase == .kept)
        #expect(w.answer(.keep, questionID: "r-1") == .ignored)
        #expect(w.answer(.stop, questionID: "r-1") == .ignored)
        // A withdrawn question: its answers are ignored.
        var v = watch()
        _ = v.observe(F.holding([200]), at: at(0))
        _ = v.observe(F.quiet, at: at(2))
        _ = v.observe(F.quiet, at: at(12))
        _ = v.observe(F.holding([200]), at: at(14))
        #expect(v.answer(.stop, questionID: "r-1") == .ignored)
        #expect(v.answer(.keep, questionID: "r-1") == .ignored)
    }

    @Test func clockGoingBackRestartsQuietTime() {
        var w = watch()
        _ = w.observe(F.holding([200]), at: at(0))
        _ = w.observe(F.quiet, at: at(20))
        #expect(w.observe(F.quiet, at: at(5)) == .none)
        #expect(w.observe(F.quiet, at: at(14.999)) == .none)
        #expect(w.observe(F.quiet, at: at(15)) == .asked(id: "r-1"))
    }
}
