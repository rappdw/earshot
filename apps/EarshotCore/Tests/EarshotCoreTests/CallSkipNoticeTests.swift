import Foundation
import Testing
import EarshotCore

struct CallSkipNoticeTests {
    private func document(skipped: [(String, String)]) -> TranscriptDocument {
        TranscriptDocument(title: "T", language: "en", languages: ChannelMap(),
                           channels: TranscriptChannels(skipped: ChannelMap(skipped)),
                           warnings: [], generatedAt: "", segments: [])
    }

    @Test func farSkipped() {
        let notices = document(skipped: [("far", "silent (peak -91.0 dB)")]).channelSkipNotices
        #expect(notices.count == 1)
        #expect(notices[0].message == "The call channel was silent.")
        #expect(notices[0].reason == "silent (peak -91.0 dB)")
        #expect(notices[0].channel == "far")
    }

    @Test func nearSkipped() {
        let notices = document(skipped: [("near", "silent (no signal)")]).channelSkipNotices
        #expect(notices.map(\.message) == ["Your microphone was silent."])
    }

    @Test func bothSkippedKeepOrder() {
        let notices = document(skipped: [("near", "a"), ("far", "b")]).channelSkipNotices
        #expect(notices.map(\.channel) == ["near", "far"])
    }

    @Test func noSkipNoNotice() throws {
        let t = try JSONDecoder().decode(EarmarkTranscript.self, from: ContractExamples.data("call-transcript-json"))
        let document = TranscriptDocument.fromCall(title: "T", transcript: t, nearSpeaker: "YOU",
                                                   requestedLanguage: nil, generatedAt: "")
        #expect(document.channelSkipNotices.isEmpty)
    }

    @Test func cliTranscriptNotice() throws {
        let json = """
        {"schema": 1, "title": "T", "segments": [],
         "channels": {"transcribed": ["near"], "skipped": {"far": "silent (peak -80.0 dB)"},
                      "harmonized_drops": 0, "duration_s": {}}}
        """
        let notices = try TranscriptDocument(data: Data(json.utf8)).channelSkipNotices
        #expect(notices == [ChannelSkipNotice(channel: "far", reason: "silent (peak -80.0 dB)")])
        #expect(notices[0].message == ChannelSkipNotice.callChannelSilent)
    }

    @Test func otherChannelIsGeneric() {
        let notices = document(skipped: [("single", "x")]).channelSkipNotices
        #expect(notices.map(\.message) == ["A channel was skipped."])
    }
}
