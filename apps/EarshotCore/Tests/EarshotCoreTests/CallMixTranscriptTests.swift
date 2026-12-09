import Foundation
import Testing
import EarshotCore

struct CallMixTranscriptTests {
    private typealias Line = (Double, Double, String)

    private func answer(mix: [Line], far: [Line], nearReport: CallChannelReport? = nil,
                        farReport: CallChannelReport? = nil, warnings: [String] = [], dropped: Int? = 0,
                        extra: [EarmarkTranscript.Segment] = []) -> EarmarkTranscript {
        let near = nearReport ?? CallChannelReport(status: .transcribed, language: "en", durationSeconds: 8.4)
        let remote = farReport ?? CallChannelReport(status: .transcribed, language: "de", durationSeconds: 12.0)
        let segments = mix.map { EarmarkTranscript.Segment(start: $0.0, end: $0.1, text: $0.2, channel: "near") }
            + far.map { EarmarkTranscript.Segment(start: $0.0, end: $0.1, text: $0.2, channel: "far") } + extra
        return EarmarkTranscript(segments: segments, warnings: warnings,
                                 channels: CallChannels(near: near, far: remote),
                                 harmonize: HarmonizeReport(enabled: false, dropped: dropped))
    }

    private func build(_ transcript: EarmarkTranscript, analysis: CallAudioAnalysis = CallAudioAnalysis(
        microphoneSilence: nil, local: LocalEvidence(frames: [Bool](repeating: false, count: 100))),
                       speaker: String = "Alex", language: String? = nil) -> TranscriptDocument {
        TranscriptDocument.fromMix(title: "Weekly sync", transcript: transcript, analysis: analysis,
                                   nearSpeaker: speaker, requestedLanguage: language,
                                   generatedAt: "2026-11-30T09:30:00+01:00")
    }

    private let talk: [Line] = [
        (0, 4, "Good morning, everyone. The   budget review is on Thursday"),
        (4, 9, "  So the migration lands on Friday, right? Yes I think we are ready to go  "),
        (9, 10, "-- ..."),
    ]
    private let remote: [Line] = [
        (0, 4, "the budget review is on Thursday"),
        (4, 6, "So the migration lands on Friday, right?"),
    ]
    private var yesEverywhere: CallAudioAnalysis {
        CallAudioAnalysis(microphoneSilence: nil, local: LocalEvidence(frames: [Bool](repeating: true, count: 700)))
    }

    @Test func everyTokenOnceInOrder() {
        let doc = build(answer(mix: talk, far: remote), analysis: yesEverywhere)
        let expected = talk.flatMap { CallLabels.tokens($0.2) }
        #expect(doc.segments.flatMap { CallLabels.tokens($0.text) } == expected)
        #expect(doc.segments.map(\.speaker).contains("Alex") && doc.segments.map(\.speaker).contains("REMOTE"))
        let textOnly = build(answer(mix: talk, far: remote), analysis: CallAudioAnalysis(microphoneSilence: nil, local: nil))
        #expect(textOnly.segments.flatMap { CallLabels.tokens($0.text) } == expected)
    }

    @Test func noFarTextAppears() {
        let far: [Line] = remote + [(20, 24, "zebra quokka narwhal armadillo")]
        let doc = build(answer(mix: talk, far: far), analysis: yesEverywhere)
        let all = doc.segments.map(\.text).joined(separator: " ").lowercased()
        for word in ["zebra", "quokka", "narwhal", "armadillo"] { #expect(!all.contains(word)) }
    }

    @Test func timesNeverRunBackwardsWithinALine() {
        let doc = build(answer(mix: talk, far: remote), analysis: yesEverywhere)
        var previousStart = -1.0
        for s in doc.segments {
            let start = s.start ?? -1, end = s.end ?? -1
            #expect(start <= end)
            #expect(start >= previousStart)
            previousStart = start
        }
        // The pieces of one line tile its time.
        let first = doc.segments.filter { ($0.start ?? 0) < 4 }
        #expect(first.first?.start == 0)
        #expect(first.last?.end == 4)
        for (a, b) in zip(first, first.dropFirst()) { #expect(a.end == b.start) }
    }

    @Test func labelsAndChannels() {
        let doc = build(answer(mix: talk, far: remote), analysis: yesEverywhere)
        for s in doc.segments {
            if s.speaker == "REMOTE" {
                #expect(s.channel == "far")
            } else {
                #expect(s.speaker == "Alex" && s.channel == "near")
            }
        }
        #expect(doc.segments.first?.text.hasPrefix("Good morning, everyone.") == true)
        #expect(doc.segments.first?.speaker == "Alex")
        #expect(doc.channels.transcribed == ["near", "far"])
        #expect(doc.languages["near"] == "en" && doc.languages["far"] == "de")
        #expect(doc.channels.durations["near"] == 8.4 && doc.channels.durations["far"] == 12.0)
        #expect(doc.title == "Weekly sync" && doc.backend == "earmark" && doc.model == nil)
        #expect(doc.language == "de")
        #expect(build(answer(mix: talk, far: remote), analysis: yesEverywhere, language: "fr").language == "fr")
    }

    @Test func userLabelIsNameOrYOU() {
        #expect(build(answer(mix: talk, far: remote), analysis: yesEverywhere, speaker: "YOU")
            .segments.first?.speaker == "YOU")
        #expect(SpeakerLabel.near(userName: nil) == "YOU")
        #expect(SpeakerLabel.near(userName: "Alex") == "Alex")
    }

    @Test func nearAudioIsMixAndDropsZero() {
        let doc = build(answer(mix: talk, far: remote, dropped: 3))
        #expect(doc.channels.harmonizedDrops == 0)
        #expect(doc.channels.nearAudio == "mix")
        #expect(doc.isFromMix)
        let text = doc.jsonText()
        #expect(text.contains("\"harmonized_drops\": 0"))
        let durationAt = text.range(of: "\"duration_s\"")
        let nearAudioAt = text.range(of: "\"near_audio\": \"mix\"")
        #expect(durationAt != nil && nearAudioAt != nil)
        if let durationAt, let nearAudioAt { #expect(durationAt.lowerBound < nearAudioAt.lowerBound) }
    }

    @Test func unknownChannelIgnored() {
        let extra = [EarmarkTranscript.Segment(start: 1, end: 2, text: "stray words here", channel: "side"),
                     EarmarkTranscript.Segment(start: 1, end: 2, text: "nil channel words", channel: nil)]
        let doc = build(answer(mix: talk, far: remote, extra: extra), analysis: yesEverywhere)
        let all = doc.segments.map(\.text).joined(separator: " ")
        #expect(!all.contains("stray") && !all.contains("nil channel"))
    }

    @Test func skippedFarMakesAllYou() {
        let skipped = CallChannelReport(status: .skipped, reason: "silent (peak -91.0 dB)")
        let doc = build(answer(mix: talk, far: [], farReport: skipped))
        #expect(doc.segments.allSatisfy { $0.speaker == "Alex" && $0.channel == "near" })
        #expect(doc.channels.skipped["far"] == "silent (peak -91.0 dB)")
        #expect(doc.channels.transcribed == ["near"])
        #expect(doc.channelSkipNotices.map(\.message) == ["The call channel was silent."])
        #expect(!doc.warnings.contains(TranscriptDocument.textOnlyWarning) || doc.warnings.count == 1)
    }

    @Test func silentMicrophoneMakesAllRemote() {
        let reason = "silent (peak -91.0 dB)"
        let doc = build(answer(mix: talk, far: remote),
                        analysis: CallAudioAnalysis(microphoneSilence: reason, local: nil))
        #expect(doc.segments.allSatisfy { $0.speaker == "REMOTE" && $0.channel == "far" })
        #expect(doc.segments.flatMap { CallLabels.tokens($0.text) } == talk.flatMap { CallLabels.tokens($0.2) })
        #expect(doc.channels.skipped["near"] == reason)
        #expect(doc.channels.transcribed == ["far"])
        #expect(doc.languages["near"] == nil && doc.languages["far"] == "de")
        #expect(doc.channels.durations["near"] == nil && doc.channels.durations["far"] == 12.0)
        #expect(doc.channelSkipNotices.map(\.message) == ["Your microphone was silent."])
        #expect(!doc.warnings.contains(TranscriptDocument.textOnlyWarning))
    }

    @Test func skippedNearFallsBackToFar() {
        let skipped = CallChannelReport(status: .skipped, reason: "silent (no signal)")
        let doc = build(answer(mix: [], far: remote, nearReport: skipped))
        #expect(doc.segments.allSatisfy { $0.speaker == "REMOTE" && $0.channel == "far" })
        #expect(doc.segments.map(\.text) == ["the budget review is on Thursday",
                                             "So the migration lands on Friday, right?"])
        #expect(doc.channelSkipNotices.map(\.message) == ["Your microphone was silent."])
        #expect(doc.isFromMix)
    }

    @Test func textOnlyWarningOnce() {
        let text = CallAudioAnalysis(microphoneSilence: nil, local: nil)
        let doc = build(answer(mix: talk, far: remote, warnings: ["earmark said so"]), analysis: text)
        #expect(doc.warnings == ["earmark said so", TranscriptDocument.textOnlyWarning])
        #expect(TranscriptDocument.textOnlyWarning
                == "SoundMargin could not analyse the audio, so speakers were labelled from the text alone.")
        #expect(build(answer(mix: talk, far: remote), analysis: yesEverywhere).warnings.isEmpty)
    }

    @Test func markdownFollowsSegments() {
        let doc = build(answer(mix: [(3, 8, "Hello there")], far: []), analysis: yesEverywhere)
        let markdown = doc.markdown(folderName: "x")
        #expect(markdown.contains("**[00:00:03] Alex:** Hello there\n\n"))
        #expect(markdown.hasPrefix("# Transcript - Weekly sync\n\n"))
    }

    @Test func nearAudioRoundTrips() throws {
        let doc = build(answer(mix: talk, far: remote), analysis: yesEverywhere)
        let read = try TranscriptDocument(data: Data(doc.jsonText().utf8))
        #expect(read.channels.nearAudio == "mix")
        #expect(read.isFromMix)
        #expect(read.segments == doc.segments)
        #expect(read.channels.harmonizedDrops == 0)
    }

    @Test func olderTranscriptReadsWithoutIt() throws {
        let data = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/both.transcript.json"))
        let doc = try TranscriptDocument(data: data)
        #expect(doc.channels.nearAudio == nil)
        #expect(!doc.isFromMix)
        #expect(!doc.jsonText().contains("near_audio"))
        #expect(Data(doc.jsonText().utf8) == data)
    }
}
