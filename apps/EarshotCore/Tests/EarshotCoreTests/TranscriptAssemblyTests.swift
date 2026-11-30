import Foundation
import Testing
import EarshotCore

struct TranscriptAssemblyTests {
    private func transcript(_ segments: [(Double, Double, String)], language: String? = nil,
                            duration: Double? = nil, warnings: [String] = []) -> EarmarkTranscript {
        EarmarkTranscript(language: language, durationSeconds: duration,
                          segments: segments.map { .init(start: $0.0, end: $0.1, text: $0.2) }, warnings: warnings)
    }

    private func done(_ channel: MeetingChannel, _ speaker: String, _ t: EarmarkTranscript, job: String? = nil) -> ChannelResult {
        ChannelResult(channel: channel, speaker: speaker, outcome: .transcribed(t, jobLanguage: job))
    }

    private func assemble(_ results: [ChannelResult], language: String? = nil,
                          localSkips: ChannelMap<String> = ChannelMap(), drops: Int = 0) -> TranscriptDocument {
        TranscriptDocument.assemble(title: "T", results: results, localSkips: localSkips,
                                    requestedLanguage: language, harmonizedDrops: drops, generatedAt: "now")
    }

    @Test func stripsTextWithPythonWhitespace() {
        let doc = assemble([done(.far, "REMOTE", transcript([(0, 1, " \u{3000}hi\u{85}\n "), (1, 2, "\u{A0}"), (2, 3, "a\u{3000}b")]))])
        #expect(doc.segments.map(\.text) == ["hi", "", "a\u{3000}b"])
    }

    @Test func sortsByStartStably() {
        let doc = assemble([done(.far, "REMOTE", transcript([(5, 6, "a"), (1, 2, "b"), (5, 6, "c"), (1, 2, "d")]))])
        #expect(doc.segments.map(\.text) == ["b", "d", "a", "c"])
    }

    @Test func nearBeforeFarWhateverTheInputOrder() {
        let near = done(.near, "Alex", transcript([(3, 4, "n")], language: "en"))
        let far = done(.far, "REMOTE", transcript([(3, 4, "f")], language: "en"))
        for order in [[near, far], [far, near]] {
            let doc = assemble(order)
            #expect(doc.segments.map(\.text) == ["n", "f"])
            #expect(doc.channels.transcribed == ["near", "far"])
            #expect(doc.languages.entries.map(\.channel) == ["near", "far"])
        }
    }

    @Test func languageFallbacks() {
        let near = done(.near, "Alex", transcript([], language: "en"))
        let far = done(.far, "REMOTE", transcript([], language: "de"))
        #expect(assemble([near, far], language: "fr").language == "fr")
        #expect(assemble([near, far]).language == "de")
        #expect(assemble([near]).language == "en")
        // an empty far language falls through to the first value
        let farEmpty = done(.far, "REMOTE", transcript([], language: ""))
        #expect(assemble([near, farEmpty]).language == "en")
        #expect(assemble([near, farEmpty], language: "").language == "en")
        let emptyNear = done(.near, "Alex", transcript([], language: ""))
        let doc = assemble([emptyNear, farEmpty])
        #expect(doc.language == "")
        #expect(doc.languages["near"] == "")
        #expect(assemble([]).language == "")
    }

    @Test func jobLanguageWhenTranscriptHasNone() {
        let far = done(.far, "REMOTE", transcript([]), job: "de")
        let doc = assemble([far])
        #expect(doc.languages["far"] == "de")
        #expect(doc.language == "de")
        let both = done(.far, "REMOTE", transcript([], language: "en"), job: "de")
        #expect(assemble([both]).languages["far"] == "en")
    }

    @Test func skippedChannelWarnsAndStaysTranscribed() {
        let near = done(.near, "Alex", transcript([(0, 1, "x")], language: "en"))
        for (reason, text) in [(nil, "no reason given"), ("", "no reason given"), ("no speech found", "no speech found")] as [(String?, String)] {
            let far = ChannelResult(channel: .far, speaker: "REMOTE", outcome: .skipped(reason: reason))
            let doc = assemble([near, far])
            #expect(doc.warnings == ["far: earmark skipped the job (\(text))"])
            #expect(doc.channels.transcribed == ["near", "far"])
            #expect(doc.languages["far"] == nil)
            #expect(doc.segments.count == 1)
        }
    }

    @Test func transcriptWarningsArePrefixed() {
        let doc = assemble([
            done(.near, "Alex", transcript([], warnings: ["a", "b"])),
            done(.far, "REMOTE", transcript([], warnings: ["c"])),
        ])
        #expect(doc.warnings == ["near: a", "near: b", "far: c"])
    }

    @Test func durationsOnlyWhenPresent() {
        let doc = assemble([done(.near, "Alex", transcript([], duration: 9.5)), done(.far, "REMOTE", transcript([]))])
        #expect(doc.channels.durations.entries.map(\.channel) == ["near"])
        #expect(doc.channels.durations["near"] == 9.5)
    }

    @Test func localSkipsAndDropsPassThrough() {
        let skips = ChannelMap<String>([("near", "silent (peak -90.0 dB)")])
        let doc = assemble([done(.far, "REMOTE", transcript([]))], localSkips: skips, drops: 4)
        #expect(doc.channels.skipped == skips)
        #expect(doc.channels.harmonizedDrops == 4)
    }

    @Test func modelIsNull() {
        let doc = assemble([done(.far, "REMOTE", transcript([(0, 1, "x")]))])
        #expect(doc.model == nil)
        #expect(doc.backend == "earmark")
        #expect(doc.schema == 1)
        #expect(doc.jsonText().contains("\"model\": null"))
        #expect(doc.jsonText().contains("\"schema\": 1,"))
    }

    @Test func segmentsCarryChannelAndSpeaker() {
        let doc = assemble([done(.near, "Alex", transcript([(0.5, 1.5, "hi")]))])
        #expect(doc.segments == [TranscriptSegment(speaker: "Alex", channel: "near", start: 0.5, end: 1.5, text: "hi")])
    }
}
