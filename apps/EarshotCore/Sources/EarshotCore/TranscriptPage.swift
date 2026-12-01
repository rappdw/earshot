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

/// What the transcript screen shows: plain lines, never Markdown.
public struct TranscriptPage: Sendable, Equatable {
    public static let noSpeech = "earmark found no speech in this recording."

    /// The document's title, else the folder name.
    public let title: String
    public let lines: [TranscriptLine]

    /// Segments with empty text are left out (as transcript.md does). Speakers
    /// are shown only when the kept segments have more than one distinct speaker.
    public init(document: TranscriptDocument, folderName: String) {
        title = document.title.isEmpty ? folderName : document.title
        let kept = document.segments.filter { !$0.text.isEmpty }
        let showSpeakers = Set(kept.map(\.speaker)).count > 1
        lines = kept.enumerated().map { index, segment in
            TranscriptLine(id: index, timestamp: TranscriptDocument.timestamp(segment.start),
                           speaker: showSpeakers ? segment.speaker : nil, text: segment.text)
        }
    }

    /// Each line "[HH:MM:SS] text" or "[HH:MM:SS] SPEAKER: text", joined by a
    /// blank line; `noSpeech` when there are no lines.
    public var plainText: String {
        if lines.isEmpty { return Self.noSpeech }
        return lines.map { line in
            if let speaker = line.speaker { return "[\(line.timestamp)] \(speaker): \(line.text)" }
            return "[\(line.timestamp)] \(line.text)"
        }.joined(separator: "\n\n")
    }
}
