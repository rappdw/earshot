import Foundation
import Testing
import EarshotCore

struct CallTranscriptUnknownStatusTests {
    @Test func unknownStatusCountsAsTranscribed() {
        let channels = CallChannels(
            near: CallChannelReport(status: .transcribed, language: "en", durationSeconds: 2.0),
            far: CallChannelReport(status: .unknown("partial"), language: "de", durationSeconds: 3.5))
        let transcript = EarmarkTranscript(
            segments: [.init(start: 0.0, end: 1.0, text: "hello", channel: "far")], warnings: [], channels: channels)
        let document = TranscriptDocument.fromCall(
            title: "T", transcript: transcript, nearSpeaker: "Alex", requestedLanguage: nil,
            generatedAt: "2026-11-30T09:30:00+01:00")
        #expect(document.channels.transcribed == ["near", "far"])
        #expect(document.channels.skipped.entries.isEmpty)
        #expect(document.languages["far"] == "de")
        #expect(document.channels.durations["far"] == 3.5)
        #expect(document.channelSkipNotices.isEmpty)
    }
}
