import Foundation

public struct MeetingSearchRow: Sendable, Equatable, Identifiable {
    /// The folder name.
    public let id: String
    public let folderName: String
    public let title: String
    public let startedAt: Date?
    /// The first hit: "[HH:MM:SS] text" for a transcript hit, "Notes: text"
    /// for a notes hit. The text is verbatim.
    public let snippet: String
    public let matchCount: Int
    public let hasTranscript: Bool
    /// MacMeetingsLocation.key; the folder name unless given.
    public let key: String
    /// The meeting's context; nil for the meetings folder itself and on the iPhone.
    public let context: MeetingContext?
    /// The meeting is a link item: its title is shown on one line.
    public let isLink: Bool

    public init(folderName: String, title: String, startedAt: Date?, snippet: String,
                matchCount: Int, hasTranscript: Bool, key: String? = nil, context: MeetingContext? = nil,
                isLink: Bool = false) {
        self.isLink = isLink
        self.key = key ?? folderName
        self.context = context
        self.id = folderName
        self.folderName = folderName
        self.title = title
        self.startedAt = startedAt
        self.snippet = snippet
        self.matchCount = matchCount
        self.hasTranscript = hasTranscript
    }

    /// "1 match" or "<n> matches".
    public var matchCountText: String {
        matchCount == 1 ? "1 match" : "\(matchCount) matches"
    }
}

public enum MeetingSearchRows {
    /// Searches the meetings under `root` with no context lines and the default limit.
    public static func search(_ query: String, root: URL, timeZone: TimeZone,
                              isCancelled: () -> Bool) throws -> LibrarySearchResults {
        try search(query, layout: .standard(root), timeZone: timeZone, isCancelled: isCancelled)
    }

    /// The same over every reachable folder of `layout`.
    public static func search(_ query: String, layout: MeetingsLayout, timeZone: TimeZone,
                              isCancelled: () -> Bool) throws -> LibrarySearchResults {
        try MeetingLibrary(layout: layout, timeZone: timeZone)
            .search(query, contextLines: 0, limit: LibrarySearch.defaultLimit, isCancelled: isCancelled)
    }

    /// One row per result, in the results' order.
    public static func rows(from results: LibrarySearchResults) -> [MeetingSearchRow] {
        results.results.map { result in
            let entry = result.entry
            var snippet = ""
            if let hit = result.hits.first {
                switch hit.source {
                case .transcript: snippet = "[\(hit.line.timestamp ?? "00:00:00")] \(hit.line.text)"
                case .notes: snippet = "Notes: \(hit.line.text)"
                }
            }
            return MeetingSearchRow(folderName: entry.folder.name, title: entry.title ?? entry.folder.name,
                                    startedAt: entry.startedAt, snippet: snippet,
                                    matchCount: result.hits.count, hasTranscript: entry.hasTranscript,
                                    key: MacMeetingsLocation.key(for: entry), context: entry.context,
                                    isLink: entry.mode == .link)
        }
    }

    /// "" without a query; "No matches."; "Showing the first <n> matches." when
    /// the limit was reached; else "<n> match(es) in <m> meeting(s).".
    public static func summaryText(_ results: LibrarySearchResults) -> String {
        if results.query == nil { return "" }
        if results.hitCount == 0 { return "No matches." }
        if results.truncated { return "Showing the first \(results.hitCount) matches." }
        let matches = results.hitCount == 1 ? "1 match" : "\(results.hitCount) matches"
        let count = results.results.count
        let meetings = count == 1 ? "1 meeting" : "\(count) meetings"
        return "\(matches) in \(meetings)."
    }
}
