import Foundation

public enum TranscriptContent: Sendable, Equatable {
    case none
    case page(TranscriptPage)
    /// transcript.md verbatim (transcript.json missing or unreadable).
    case markdown(String)
    case unreadable

    public static let noTranscriptText = "There is no transcript yet."
    public static let unreadableText = "The transcript could not be read."

    /// page: TranscriptPage.plainText; markdown: the text; none: noTranscriptText;
    /// unreadable: unreadableText.
    public var displayText: String {
        switch self {
        case .none: return Self.noTranscriptText
        case .page(let page): return page.plainText
        case .markdown(let text): return text
        case .unreadable: return Self.unreadableText
        }
    }

    /// A page's seek map; empty for every other case.
    public var seekMap: TranscriptSeekMap {
        if case .page(let page) = self { return page.seekMap }
        return .empty
    }

    /// page or markdown.
    public var hasTranscript: Bool {
        switch self {
        case .page, .markdown: return true
        case .none, .unreadable: return false
        }
    }
}

public enum NotesContent: Sendable, Equatable {
    case none, text(String), unreadable

    public static let noNotesText = "There is no summary yet."
    public static let unreadableText = "The summary could not be read."

    public var displayText: String {
        switch self {
        case .none: return Self.noNotesText
        case .text(let text): return text
        case .unreadable: return Self.unreadableText
        }
    }

    /// text.
    public var hasNotes: Bool {
        if case .text = self { return true }
        return false
    }
}

/// Everything the detail pane shows for one meeting. Text passes through byte
/// for byte; nothing is parsed as Markdown, HTML or links.
public struct MacMeetingDetail: Sendable, Equatable {
    public let key: String
    public let folderName: String
    /// entry.title ?? folderName
    public let title: String
    public let context: MeetingContext?
    public let startedAt: Date?
    public let durationText: String
    public let transcript: TranscriptContent
    public let notes: NotesContent
    /// transcript.json's channelSkipNotices messages; [] otherwise.
    public let notices: [String]
    public let recordingPointer: String
    public let folderURL: URL
    /// MeetingPlaybackFiles.files(in: folderURL): the local audio the player opens.
    public let playbackFiles: [URL]
    /// Whether the meeting offers Transcribe Again or waits for it (DESIGN 4.16).
    public let transcribeAgain: MacTranscribeAgainState
    /// notes.md is still the summary of the transcript Transcribe Again replaced.
    public let summaryIsFromEarlierTranscript: Bool
    /// The link a link item was made from (meeting.json source_url); nil for every other meeting.
    public let sourceURL: String?

    /// Summarize is possible: there is a transcript and no Transcribe Again waits.
    public var canSummarize: Bool { transcript.hasTranscript && transcribeAgain.allowsSummarize }

    /// nil when the key does not parse or the folder is not a meeting directory.
    public static func load(key: String, root: URL, timeZone: TimeZone) -> MacMeetingDetail? {
        load(key: key, layout: .standard(root), timeZone: timeZone)
    }

    /// The same for a meeting in any reachable folder of `layout`.
    public static func load(key: String, layout: MeetingsLayout, timeZone: TimeZone) -> MacMeetingDetail? {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { return nil }
        let (found, _) = MeetingLibrary(layout: layout, timeZone: timeZone)
            .entry(for: folder.url, context: parsed.context, locationKey: parsed.locationKey)
        guard let entry = found else { return nil }

        var transcript = TranscriptContent.none
        var notices: [String] = []
        var jsonUnreadable = false
        var origin = TranscriptOrigin.none
        var readDocument: TranscriptDocument?
        do {
            if let document = try folder.readTranscript() {
                readDocument = document
                origin = TranscriptOrigin(document)
                transcript = .page(TranscriptPage(document: document, folderName: folder.name))
                notices = document.channelSkipNotices.map(\.message)
            }
        } catch {
            jsonUnreadable = true
            origin = .unreadable
        }
        if !transcript.hasTranscript {
            let markdownURL = folder.fileURL(MeetingFolder.transcriptMarkdownFileName)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: markdownURL.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                if let data = FileManager.default.contents(atPath: markdownURL.path),
                   String(data: data, encoding: .utf8) != nil {
                    transcript = .markdown(String(decoding: data, as: UTF8.self))
                } else {
                    transcript = .unreadable
                }
            } else {
                transcript = jsonUnreadable ? .unreadable : .none
            }
        }

        var notes = NotesContent.none
        do {
            if let text = try folder.readNotes() { notes = .text(text) }
        } catch {
            notes = .unreadable
        }

        return MacMeetingDetail(
            key: key, folderName: folder.name, title: entry.title ?? folder.name, context: entry.context,
            startedAt: entry.startedAt,
            durationText: entry.durationSeconds.map { RecordingTimeText.elapsed($0) } ?? "",
            transcript: transcript, notes: notes, notices: notices,
            recordingPointer: RecordingPointer.line(for: folder.url), folderURL: folder.url,
            playbackFiles: MeetingPlaybackFiles.files(in: folder.url),
            transcribeAgain: MacTranscribeAgain.state(of: entry, origin: { origin }),
            summaryIsFromEarlierTranscript: folder.summaryIsFromEarlierTranscript(readDocument),
            sourceURL: folder.linkSource())
    }
}
