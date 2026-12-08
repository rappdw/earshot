import Foundation
import Testing
import EarshotCore

struct CallLabelRuleTests {
    @Test func localEvidenceIndexAndSeconds() {
        var frames = [Bool](repeating: false, count: 100)
        for i in 10..<20 { frames[i] = true }
        let local = LocalEvidence(frames: frames)
        #expect(LocalEvidence.frameSeconds == 0.016)
        #expect(local.index(0) == 0)
        #expect(local.index(-5) == 0)
        #expect(local.index(0.016) == 1)
        #expect(local.index(0.0319) == 1)
        #expect(local.index(0.032) == 2)
        #expect(local.index(1000) == 99)
        // Both ends are included.
        #expect(local.seconds(from: 10 * 0.016, to: 19 * 0.016) == 10 * 0.016)
        #expect(local.seconds(from: 0, to: 1000) == 10 * 0.016)
        #expect(local.seconds(from: 1, to: 0.5) == 0)
        #expect(LocalEvidence(frames: []).seconds(from: 0, to: 1) == 0)
    }

    @Test func nonFiniteTimesDoNotTrap() {
        let local = LocalEvidence(frames: [Bool](repeating: true, count: 50))
        #expect(local.index(.nan) == 0)
        #expect(local.index(.infinity) == 49)
        #expect(local.index(-.infinity) == 0)
        #expect(local.seconds(from: .nan, to: .infinity) == 50 * LocalEvidence.frameSeconds)
        let lines = [CallLine(start: .nan, end: .infinity, text: "one two three four five six seven eight nine")]
        let far = [CallLine(start: 0, end: 1, text: "one two three")]
        _ = CallLabels.labelCall(mix: lines, far: far, local: local)
        _ = CallLabels.labelCall(mix: [CallLine(start: 5, end: 1, text: "one two three four")], far: far, local: local)
    }

    @Test func lineOverTheCellCapHasNoAnchors() {
        let words = (0..<4_001).map { _ in "same" }
        #expect((words.count + 1) * (words.count + 1) > CallLabels.maxCells)
        #expect(CallLabels.anchors(words, words).isEmpty)
        let small = (0..<10).map { _ in "same" }
        #expect(!CallLabels.anchors(small, small).isEmpty)
    }

    @Test func forcedLabelsJoinTokens() {
        let mix = [
            CallLine(start: 5, end: 7, text: "  later\tline  "),
            CallLine(start: 0, end: 2, text: "  first   line "),
            CallLine(start: 3, end: 4, text: "   "),
            CallLine(start: 0, end: 1, text: "same start"),
        ]
        let out = CallLabels.forced(mix: mix, isYou: true)
        #expect(out.map(\.text) == ["first line", "same start", "later line"])
        #expect(out.allSatisfy { $0.isYou })
        #expect(out.map(\.start) == [0, 0, 5])
        #expect(out.map(\.end) == [2, 1, 7])
        #expect(CallLabels.forced(mix: mix, isYou: false).allSatisfy { !$0.isYou })
    }

    @Test func labelCallAgreesWithItsWorkedExample() {
        let far = [CallLine(start: 0, end: 5, text: "So the migration lands on Friday, right?")]
        let mix = [CallLine(start: 0, end: 8, text: "So the migration lands on Friday, right? Yes I think we are ready to go.")]
        let out = CallLabels.labelCall(mix: mix, far: far, local: nil)
        #expect(out.map(\.isYou) == [false, true])
        #expect(out[0].end == 0.0 + 8.0 * 7.0 / 15.0)
    }
}
