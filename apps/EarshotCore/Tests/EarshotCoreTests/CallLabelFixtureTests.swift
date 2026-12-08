import Foundation
import Testing
import EarshotCore

/// The Swift text rule against apps/ci/call_labels.py's fixture.
struct CallLabelFixtureTests {
    struct Fixture: Decodable {
        struct Anchor: Decodable { let a: [String]; let b: [String]; let anchors: [[Int]] }
        struct Segment: Decodable { let channel: String; let start: Double; let end: Double; let text: String }
        struct Local: Decodable { let frames: Int; let on: [[Int]] }
        struct Expected: Decodable { let speaker: String; let start: Double; let end: Double; let text: String }
        struct Call: Decodable {
            let name: String
            let segments: [Segment]
            let local: Local?
            let expected: [Expected]
        }
        struct Normalize: Decodable { let text: String; let words: [String] }
        struct Tokens: Decodable { let text: String; let tokens: [String] }
        let anchors: [Anchor]
        let calls: [Call]
        let normalize: [Normalize]
        let tokens: [Tokens]
    }

    static let fixture: Fixture = {
        // swiftlint:disable:next force_try
        let data = try! Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-labels.json"))
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Fixture.self, from: data)
    }()

    @Test func normalizeMatches() {
        #expect(!Self.fixture.normalize.isEmpty)
        for c in Self.fixture.normalize {
            #expect(CallLabels.normalizedWords(c.text) == c.words, "normalize \(c.text.debugDescription)")
        }
    }

    @Test func tokensMatch() {
        #expect(!Self.fixture.tokens.isEmpty)
        for c in Self.fixture.tokens {
            #expect(CallLabels.tokens(c.text) == c.tokens, "tokens \(c.text.debugDescription)")
        }
    }

    @Test func anchorsMatch() {
        #expect(Self.fixture.anchors.count >= 8)
        for c in Self.fixture.anchors {
            let got = CallLabels.anchors(c.a, c.b).map { [$0.a, $0.b, $0.length] }
            #expect(got == c.anchors, "anchors \(c.a) \(c.b)")
        }
    }

    static func evidence(_ spec: Fixture.Local?) -> LocalEvidence? {
        guard let spec else { return nil }
        var frames = [Bool](repeating: false, count: spec.frames)
        for range in spec.on {
            for i in range[0]..<range[1] { frames[i] = true }
        }
        return LocalEvidence(frames: frames)
    }

    @Test func callsMatch() {
        for c in Self.fixture.calls {
            let mix = c.segments.filter { $0.channel == "near" }.map { CallLine(start: $0.start, end: $0.end, text: $0.text) }
            let far = c.segments.filter { $0.channel == "far" }.map { CallLine(start: $0.start, end: $0.end, text: $0.text) }
            let got = CallLabels.labelCall(mix: mix, far: far, local: Self.evidence(c.local))
            #expect(got.count == c.expected.count, "\(c.name): segment count")
            for (g, e) in zip(got, c.expected) {
                #expect(g.isYou == (e.speaker == "you"), "\(c.name): speaker of \(e.text)")
                #expect(g.start == e.start, "\(c.name): start of \(e.text)")
                #expect(g.end == e.end, "\(c.name): end of \(e.text)")
                #expect(g.text == e.text, "\(c.name): text")
            }
        }
    }

    @Test func fixtureCoversTheBriefsCases() {
        let names = Set(Self.fixture.calls.map(\.name))
        let required = [
            "all-remote", "all-operator", "all-operator-no-evidence", "both-in-one-line", "one-word-difference",
            "two-word-difference", "long-unmatched-with-evidence", "long-unmatched-without-evidence",
            "evidence-threshold-edge", "per-word-threshold-edge", "short-anchor-inside-operator-turn",
            "adjacent-anchors", "number-written-differently", "token-majority-tie", "punctuation-only-tokens",
            "punctuation-only-line", "far-outside-window", "far-at-window-edge", "no-far-words-nearby",
            "far-lines-only-punctuation", "empty-text", "text-only-branch", "repeated-phrase-tie",
            "unsorted-input", "unicode-words",
        ]
        for name in required { #expect(names.contains(name), "missing \(name)") }
        // The threshold cases are really on both sides of the edge.
        let edge = Self.fixture.calls.first { $0.name == "evidence-threshold-edge" }
        #expect(edge?.expected.map(\.speaker) == ["remote", "remote", "you", "remote"])
        let perWord = Self.fixture.calls.first { $0.name == "per-word-threshold-edge" }
        #expect(perWord?.expected.map(\.speaker) == ["remote", "remote", "you", "remote"])
        // A text-only case and an evidence case both exist.
        #expect(Self.fixture.calls.contains { $0.local == nil })
        #expect(Self.fixture.calls.contains { $0.local != nil })
    }
}
