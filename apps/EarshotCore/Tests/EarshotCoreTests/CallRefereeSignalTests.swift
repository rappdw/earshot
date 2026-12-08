import Foundation
import Testing
import EarshotCore

/// The referee on generated call signals: the echo of the call audio is not
/// local sound, the user's voice is, whatever the echo's delay or level.
struct CallRefereeSignalTests {
    private func check(_ signal: CallSignals.Rendered, turns: [CallSignals.Turn], remote: Bool = true,
                       local: Bool = true) throws {
        let evidence = try #require(CallSignals.evidence(signal))
        if remote {
            for (i, score) in CallSignals.remoteScores(turns, evidence).enumerated() {
                #expect(score >= 0.9, "remote turn \(i) scored \(score)")
            }
        }
        if local {
            for (i, score) in CallSignals.localScores(turns, signal, evidence).enumerated() {
                #expect(score >= 0.9, "local turn \(i) scored \(score)")
            }
        }
    }

    @Test(arguments: [0, 50, 100, 150])
    func echoOnlyIsNotLocal(delayMs: Int) throws {
        let turns = CallSignals.seventySeconds
        let signal = CallSignals.render(turns: turns, seconds: 70, delaySamples: delayMs * 16)
        try check(signal, turns: turns, local: false)
    }

    @Test(arguments: [0, 50, 100, 150])
    func localWithCallQuietIsLocal(delayMs: Int) throws {
        let turns = CallSignals.seventySeconds
        let signal = CallSignals.render(turns: turns, seconds: 70, delaySamples: delayMs * 16)
        try check(signal, turns: turns, remote: false)
    }

    @Test func echoLevelStepHalfWay() throws {
        let turns = CallSignals.alternating(seconds: 150)
        let signal = CallSignals.render(turns: turns, seconds: 150, delaySamples: 1_200,
                                        gain: { $0 < 75 ? 0.5 : 1.0 })
        let evidence = try #require(CallSignals.evidence(signal))
        let remote = CallSignals.remoteScores(turns, evidence)
        let local = CallSignals.localScores(turns, signal, evidence)
        let remoteTurns = turns.filter(\.isRemote)
        let localTurns = turns.filter { !$0.isRemote }
        #expect(remoteTurns.contains { $0.end < 75 } && remoteTurns.contains { $0.start > 75 })
        #expect(localTurns.contains { $0.end < 75 } && localTurns.contains { $0.start > 75 })
        for (turn, score) in zip(remoteTurns, remote) { #expect(score >= 0.9, "remote at \(turn.start) scored \(score)") }
        for (turn, score) in zip(localTurns, local) { #expect(score >= 0.9, "local at \(turn.start) scored \(score)") }
    }

    @Test func headphonesSpeechIsLocal() throws {
        let turns = CallSignals.seventySeconds
        let signal = CallSignals.render(turns: turns, seconds: 70, delaySamples: 0, echo: false)
        try check(signal, turns: turns)
    }
}
