import Foundation
import Testing
import EarshotCore

struct TranscriptSeekMapTests {
    private func page(_ segments: [TranscriptSegment]) -> TranscriptPage {
        TranscriptPage(document: TranscriptDocument(
            title: "T", language: "en", languages: ChannelMap(), channels: TranscriptChannels(), warnings: [],
            generatedAt: "2026-11-30T09:00:00+00:00", segments: segments), folderName: "f")
    }

    private func seg(_ text: String, speaker: String = "ROOM", start: Double? = 0) -> TranscriptSegment {
        TranscriptSegment(speaker: speaker, channel: "far", start: start, end: nil, text: text)
    }

    @Test func singleLineRange() {
        let p = page([seg("hello", start: 62.4)])
        #expect(p.seekMap.targets == [TranscriptSeekTarget(utf16Range: 0..<10, seconds: 62.4)])
        #expect(p.seekMap.seconds(atUTF16Offset: 3) == 62.4)
    }

    @Test func rangeEndsIncluded() {
        let p = page([seg("hello", start: 62.4)])
        #expect(p.seekMap.seconds(atUTF16Offset: 0) == 62.4)
        #expect(p.seekMap.seconds(atUTF16Offset: 10) == 62.4)
        #expect(p.seekMap.seconds(atUTF16Offset: 11) == nil)
        #expect(p.seekMap.seconds(atUTF16Offset: -1) == nil)
    }

    @Test func secondLineOffsetCountsBlankLine() {
        let p = page([seg("hello", start: 5), seg("again", start: 65.5)])
        let text = p.plainText
        let second = (text as NSString).range(of: "[00:01:05]").location
        #expect(second == "[00:00:05] hello\n\n".utf16.count)
        #expect(p.seekMap.targets[1].utf16Range == second..<(second + 10))
        #expect(p.seekMap.seconds(atUTF16Offset: second) == 65.5)
    }

    @Test func speakerLinesSameRange() {
        let p = page([seg("a", speaker: "ROOM", start: 1), seg("b", speaker: "YOU", start: 2)])
        #expect(p.plainText == "[00:00:01] ROOM: a\n\n[00:00:02] YOU: b")
        let second = "[00:00:01] ROOM: a\n\n".utf16.count
        #expect(p.seekMap.targets.map(\.utf16Range) == [0..<10, second..<(second + 10)])
    }

    @Test func utf16CountsAstralCharacters() {
        let p = page([seg("hi \u{1F600}", start: 1), seg("x", start: 2)])
        let second = "[00:00:01] hi \u{1F600}\n\n".utf16.count
        #expect("[00:00:01] hi \u{1F600}\n\n".count != second)
        #expect(p.seekMap.targets[1].utf16Range.lowerBound == second)
        #expect((p.plainText as NSString).substring(with: NSRange(second..<(second + 10))) == "[00:00:02]")
    }

    @Test func longHoursTimestampWidth() {
        let p = page([seg("late", start: 360_000)])
        #expect(p.lines[0].timestamp == "100:00:00")
        #expect(p.seekMap.targets[0].utf16Range == 0..<11)
        #expect(p.seekMap.targets[0].seconds == 360_000)
    }

    @Test func missingOrNegativeStartIsZero() {
        let p = page([seg("a", start: nil), seg("b", start: -4), seg("c", start: .infinity), seg("d", start: .nan)])
        #expect(p.seekMap.targets.map(\.seconds) == [0, 0, 0, 0])
        #expect(p.seekMap.targets.count == 4)
        #expect(p.seekMap.targets.allSatisfy { $0.utf16Range.count > 0 })
    }

    @Test func emptyPageHasNoTargets() {
        let p = page([])
        #expect(p.seekMap == .empty)
        #expect(p.seekMap.targets.isEmpty)
        #expect(p.seekMap.seconds(atUTF16Offset: 0) == nil)
    }

    @Test func betweenLinesIsNil() {
        let p = page([seg("hello", start: 1), seg("again", start: 2)])
        #expect(p.seekMap.seconds(atUTF16Offset: 12) == nil)
        #expect(p.seekMap.seconds(atUTF16Offset: 1000) == nil)
    }

    @Test func skippedEmptySegmentsNotCounted() {
        let p = page([seg("one", start: 1), seg("", start: 2), seg("three", start: 3)])
        #expect(p.seekMap.targets.map(\.seconds) == [1, 3])
        let second = "[00:00:01] one\n\n".utf16.count
        #expect(p.seekMap.targets[1].utf16Range.lowerBound == second)
    }

    @Test func plainTextUnchanged() {
        let p = page([seg("one", speaker: "A", start: 1), seg("", start: 2), seg("two", speaker: "B", start: 61)])
        #expect(p.plainText == "[00:00:01] A: one\n\n[00:01:01] B: two")
    }

    @Test func contentExposesTheMap() {
        let p = page([seg("hello", start: 3)])
        #expect(TranscriptContent.page(p).seekMap == p.seekMap)
        #expect(TranscriptContent.markdown("x").seekMap == .empty)
        #expect(TranscriptContent.none.seekMap == .empty)
        #expect(TranscriptContent.unreadable.seekMap == .empty)
    }
}
