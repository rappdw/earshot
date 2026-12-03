import Foundation

public struct TranscriptLine: Sendable, Equatable, Identifiable {
    /// Index in the page.
    public let id: Int
    /// "HH:MM:SS".
    public let timestamp: String
    /// nil unless the page shows speakers.
    public let speaker: String?
    /// The segment's text, verbatim.
    public let text: String

    public init(id: Int, timestamp: String, speaker: String?, text: String) {
        self.id = id
        self.timestamp = timestamp
        self.speaker = speaker
        self.text = text
    }
}

/// The "[HH:MM:SS]" span of one line in `TranscriptPage.plainText`, and where
/// that line's segment starts.
public struct TranscriptSeekTarget: Sendable, Equatable {
    /// In UTF-16 code units, the unit text views index by.
    public let utf16Range: Range<Int>
    /// The segment's start: finite and >= 0, else 0.
    public let seconds: Double

    public init(utf16Range: Range<Int>, seconds: Double) {
        self.utf16Range = utf16Range
        self.seconds = seconds
    }
}

public struct TranscriptSeekMap: Sendable, Equatable {
    public static let empty = TranscriptSeekMap(targets: [])

    public let targets: [TranscriptSeekTarget]

    public init(targets: [TranscriptSeekTarget]) { self.targets = targets }

    /// The seconds of the target whose range contains offset, with both ends
    /// included (lowerBound...upperBound); nil otherwise.
    public func seconds(atUTF16Offset offset: Int) -> Double? {
        targets.first { offset >= $0.utf16Range.lowerBound && offset <= $0.utf16Range.upperBound }?.seconds
    }
}

/// What the transcript screen shows: plain lines, never Markdown.
public struct TranscriptPage: Sendable, Equatable {
    public static let noSpeech = "earmark found no speech in this recording."

    /// The document's title, else the folder name.
    public let title: String
    public let lines: [TranscriptLine]
    /// Where each line's timestamp sits in `plainText`, and where it seeks to.
    public let seekMap: TranscriptSeekMap

    /// Segments with empty text are left out (as transcript.md does). Speakers
    /// are shown only when the kept segments have more than one distinct speaker.
    public init(document: TranscriptDocument, folderName: String) {
        title = document.title.isEmpty ? folderName : document.title
        let kept = document.segments.filter { !$0.text.isEmpty }
        let showSpeakers = Set(kept.map(\.speaker)).count > 1
        let built = kept.enumerated().map { index, segment in
            TranscriptLine(id: index, timestamp: TranscriptDocument.timestamp(segment.start),
                           speaker: showSpeakers ? segment.speaker : nil, text: segment.text)
        }
        lines = built
        var targets: [TranscriptSeekTarget] = []
        var offset = 0
        for (index, line) in built.enumerated() {
            let start = kept[index].start ?? 0
            let stamp = ("[" + line.timestamp + "]").utf16.count
            targets.append(TranscriptSeekTarget(utf16Range: offset..<(offset + stamp),
                                                seconds: start.isFinite && start >= 0 ? start : 0))
            offset += Self.lineText(line).utf16.count + 2
        }
        seekMap = targets.isEmpty ? .empty : TranscriptSeekMap(targets: targets)
    }

    private static func lineText(_ line: TranscriptLine) -> String {
        if let speaker = line.speaker { return "[\(line.timestamp)] \(speaker): \(line.text)" }
        return "[\(line.timestamp)] \(line.text)"
    }

    /// Each line "[HH:MM:SS] text" or "[HH:MM:SS] SPEAKER: text", joined by a
    /// blank line; `noSpeech` when there are no lines.
    public var plainText: String {
        if lines.isEmpty { return Self.noSpeech }
        return lines.map(Self.lineText).joined(separator: "\n\n")
    }
}
