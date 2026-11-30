import Foundation
import Testing
import EarshotCore

struct CallTranscriptAssemblyTests {
    private static let generatedAt = "2026-11-30T09:30:00+01:00"

    private func folder(mode: String = "call") throws -> (MeetingFolder, URL) {
        let dir = try RepoFiles.temporaryDirectory()
        try Data("{\"title\": \"Weekly sync\", \"mode\": \"\(mode)\"}\n".utf8)
            .write(to: dir.appendingPathComponent("meeting.json"))
        return (MeetingFolder(url: dir), dir)
    }

    private func example() throws -> EarmarkTranscript {
        try JSONDecoder().decode(EarmarkTranscript.self, from: ContractExamples.data("call-transcript-json"))
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/\(name)"))
    }

    private func report(_ language: String? = "en", duration: Double? = 1.0) -> CallChannelReport {
        CallChannelReport(status: .transcribed, language: language, durationSeconds: duration)
    }

    private func make(_ segments: [EarmarkTranscript.Segment] = [], channels: CallChannels? = nil,
                      warnings: [String] = [], requested: String? = nil) -> TranscriptDocument {
        TranscriptDocument.fromCall(
            title: "T", transcript: EarmarkTranscript(segments: segments, warnings: warnings, channels: channels),
            nearSpeaker: "Alex", requestedLanguage: requested, generatedAt: Self.generatedAt)
    }

    @Test func contractExampleMatchesCLIWriter() throws {
        let (folder, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let document = folder.makeCallTranscript(try example(), userName: "Alex", requestedLanguage: "en",
                                                 generatedAt: Self.generatedAt)
        try folder.writeTranscript(document)
        let json = try Data(contentsOf: dir.appendingPathComponent("transcript.json"))
        let markdown = try Data(contentsOf: dir.appendingPathComponent("transcript.md"))
        let expectedJSON = try fixture("both.transcript.json")
        let expectedMarkdown = try fixture("both.transcript.md")
        #expect(json == expectedJSON)
        #expect(markdown == expectedMarkdown)
    }

    @Test func skippedFarMatchesCLIWriter() throws {
        let (folder, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let transcript = EarmarkTranscript(
            segments: [.init(start: 0.0, end: 4.0, text: "Good morning, everyone.", channel: "near")],
            warnings: [],
            channels: CallChannels(
                near: CallChannelReport(status: .transcribed, reason: nil, language: "en",
                                        durationSeconds: 8.4, peakDBFS: -6.0),
                far: CallChannelReport(status: .skipped, reason: "silent (peak -91.0 dB)", language: nil,
                                       durationSeconds: nil, peakDBFS: -91.0)),
            harmonize: HarmonizeReport(enabled: true, dropped: 0))
        let document = folder.makeCallTranscript(transcript, userName: nil, requestedLanguage: nil,
                                                 generatedAt: Self.generatedAt)
        let expected = try fixture("skipped-far.transcript.json")
        #expect(Data(document.jsonText().utf8) == expected)
    }

    @Test func nearIsYouWithoutName() throws {
        let (folder, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let document = folder.makeCallTranscript(try example(), userName: "  ", requestedLanguage: nil,
                                                 generatedAt: Self.generatedAt)
        #expect(document.segments[0].speaker == "YOU")
    }

    @Test func farIsRemoteInPersonFolder() throws {
        let (folder, dir) = try folder(mode: "in-person"); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(folder.isInPerson())
        let document = folder.makeCallTranscript(try example(), userName: "Alex", requestedLanguage: nil,
                                                 generatedAt: Self.generatedAt)
        #expect(document.segments.map(\.speaker) == ["Alex", "REMOTE", "REMOTE"])
    }

    @Test func skipWithoutReason() {
        let channels = CallChannels(near: report(), far: CallChannelReport(status: .skipped))
        #expect(make(channels: channels).channels.skipped["far"] == "no reason given")
        let blank = CallChannels(near: report(), far: CallChannelReport(status: .skipped, reason: ""))
        #expect(make(channels: blank).channels.skipped["far"] == "no reason given")
    }

    @Test func unknownSegmentChannel() {
        let document = make([.init(start: 0, end: 1, text: "a", channel: "both"),
                             .init(start: 1, end: 2, text: "b")])
        #expect(document.segments.map(\.speaker) == ["?", "?"])
        #expect(document.segments.map(\.channel) == ["both", nil])
    }

    @Test func languageRule() {
        let en = report("en"), de = report("de")
        #expect(make(channels: CallChannels(near: de, far: en), requested: "fr").language == "fr")
        #expect(make(channels: CallChannels(near: de, far: en)).language == "en")
        #expect(make(channels: CallChannels(near: de, far: nil)).language == "de")
        #expect(make(channels: CallChannels(near: de, far: report(nil))).language == "de")
        #expect(make(channels: CallChannels(near: nil, far: nil)).language == "")
        #expect(make(channels: nil).language == "")
        #expect(make(channels: CallChannels(near: report(nil), far: nil)).language == "")
    }

    @Test func languagesAndDurationsFollowTranscribedChannels() {
        let document = make(channels: CallChannels(near: report("en", duration: 2.5),
                                                   far: CallChannelReport(status: .skipped, language: "de", durationSeconds: 9)))
        #expect(document.channels.transcribed == ["near"])
        #expect(document.languages.entries.map(\.channel) == ["near"])
        #expect(document.channels.durations.entries.map(\.channel) == ["near"])
    }

    @Test func noChannelsBlockMeansNothingTranscribed() {
        let document = make([.init(start: 0, end: 1, text: "x", channel: "near")], channels: nil)
        #expect(document.channels.transcribed.isEmpty)
        #expect(document.channels.skipped.isEmpty)
    }

    @Test func warningsAreVerbatim() {
        let document = make(warnings: ["no speech found on the far channel"])
        #expect(document.warnings == ["no speech found on the far channel"])
    }

    @Test func harmonizedDropsNeverNegative() {
        let t = EarmarkTranscript(segments: [], channels: CallChannels(near: nil, far: nil),
                                  harmonize: HarmonizeReport(enabled: true, dropped: -3))
        let document = TranscriptDocument.fromCall(title: "", transcript: t, nearSpeaker: "YOU",
                                                   requestedLanguage: nil, generatedAt: "")
        #expect(document.channels.harmonizedDrops == 0)
    }

    @Test func textIsStrippedAndEmptyKept() {
        let document = make([.init(start: 0, end: 1, text: "  hi \n", channel: "near"),
                             .init(start: 1, end: 2, text: "  ", channel: "far")])
        #expect(document.segments.map(\.text) == ["hi", ""])
    }

    @Test func segmentsStableByStart() {
        let document = make([.init(start: 1, end: 2, text: "first", channel: "far"),
                             .init(start: 0, end: 1, text: "zero", channel: "near"),
                             .init(start: 1, end: 2, text: "second", channel: "near")])
        #expect(document.segments.map(\.text) == ["zero", "first", "second"])
    }

    @Test func roundTripThroughFolder() throws {
        let (folder, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let document = folder.makeCallTranscript(try example(), userName: "Alex", requestedLanguage: nil,
                                                 generatedAt: Self.generatedAt)
        try folder.writeTranscript(document)
        let back = try #require(try folder.readTranscript())
        #expect(back.channels == document.channels)
        #expect(back.channels.harmonizedDrops == 1)
    }
}
