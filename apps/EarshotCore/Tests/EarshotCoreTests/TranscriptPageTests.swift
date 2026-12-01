import Foundation
import Testing
import EarshotCore

struct TranscriptPageTests {
    private func document(title: String = "Weekly sync", _ segments: [TranscriptSegment]) -> TranscriptDocument {
        TranscriptDocument(title: title, language: "en", languages: ChannelMap(),
                           channels: TranscriptChannels(), warnings: [], generatedAt: "2026-11-30T09:00:00+00:00",
                           segments: segments)
    }

    private func segment(_ text: String, speaker: String = "ROOM", start: Double? = 0) -> TranscriptSegment {
        TranscriptSegment(speaker: speaker, channel: "far", start: start, end: nil, text: text)
    }

    @Test func linesHaveTimestampsAndText() {
        let page = TranscriptPage(document: document([segment("hello", start: 62)]), folderName: "f")
        #expect(page.lines == [TranscriptLine(id: 0, timestamp: "00:01:02", speaker: nil, text: "hello")])
        #expect(page.plainText == "[00:01:02] hello")
    }

    @Test func emptySegmentsAreSkipped() {
        let page = TranscriptPage(document: document([segment("one"), segment("", start: 5), segment("two", start: 6)]),
                                  folderName: "f")
        #expect(page.lines.map(\.text) == ["one", "two"])
        #expect(page.lines.map(\.id) == [0, 1])
        #expect(page.plainText == "[00:00:00] one\n\n[00:00:06] two")
    }

    @Test func speakersOnlyWhenSeveral() {
        let one = TranscriptPage(document: document([segment("a"), segment("b")]), folderName: "f")
        #expect(one.lines.allSatisfy { $0.speaker == nil })
        let two = TranscriptPage(document: document([segment("a"), segment("hi", speaker: "YOU", start: 1)]),
                                 folderName: "f")
        #expect(two.plainText == "[00:00:00] ROOM: a\n\n[00:00:01] YOU: hi")
    }

    @Test func noSpeechNotice() {
        let page = TranscriptPage(document: document([]), folderName: "f")
        #expect(page.lines.isEmpty)
        #expect(page.plainText == TranscriptPage.noSpeech)
        #expect(TranscriptPage.noSpeech == "earmark found no speech in this recording.")
    }

    @Test func textIsVerbatim() {
        let text = "**bold** <a href=\"x\"> and https://e.invalid"
        let page = TranscriptPage(document: document([segment(text)]), folderName: "f")
        #expect(page.plainText == "[00:00:00] " + text)
    }

    @Test func titleFallsBackToFolderName() {
        #expect(TranscriptPage(document: document(title: "", []), folderName: "2026-11-30_090000").title
            == "2026-11-30_090000")
        #expect(TranscriptPage(document: document([]), folderName: "f").title == "Weekly sync")
    }
}
