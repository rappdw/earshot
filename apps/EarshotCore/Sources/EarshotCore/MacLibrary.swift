import Foundation

public enum MacLibrarySection: String, Sendable, Hashable, CaseIterable {
    case all, business, personal, other

    /// "All meetings", "Business", "Personal", "Other".
    public var title: String {
        switch self {
        case .all: return "All meetings"
        case .business: return "Business"
        case .personal: return "Personal"
        case .other: return "Other"
        }
    }

    /// all: any; business/personal: that context; other: context == nil.
    public func contains(_ entry: LibraryEntry) -> Bool {
        switch self {
        case .all: return true
        case .business: return entry.context == .business
        case .personal: return entry.context == .personal
        case .other: return entry.context == nil
        }
    }
}

public struct MacLibrarySidebarItem: Sendable, Equatable, Identifiable {
    public let section: MacLibrarySection
    public let count: Int
    public var id: MacLibrarySection { section }

    public init(section: MacLibrarySection, count: Int) {
        self.section = section
        self.count = count
    }

    /// all, business, personal always; other only when its count > 0. In that order.
    public static func items(for scan: LibraryScan) -> [MacLibrarySidebarItem] {
        MacLibrarySection.allCases.compactMap { section in
            let count = scan.entries.filter { section.contains($0) }.count
            if section == .other, count == 0 { return nil }
            return MacLibrarySidebarItem(section: section, count: count)
        }
    }
}

public struct MacLibraryRow: Sendable, Equatable, Identifiable {
    /// MacMeetingsLocation.key
    public let id: String
    public let folderName: String
    /// entry.title ?? folderName (user text, verbatim)
    public let title: String
    public let context: MeetingContext?
    public let startedAt: Date?
    /// RecordingTimeText.elapsed, "" when unknown.
    public let durationText: String
    /// transcript.json is a file.
    public let hasTranscript: Bool
    public let hasNotes: Bool
    /// far_remote or near_me audio exists (any size).
    public let hasAudio: Bool
    /// .earmark.json exists.
    public let hasTranscriptionJob: Bool
    /// The survey says this call offers Transcribe Again (DESIGN 4.16).
    public let canTranscribeAgain: Bool
    /// The survey says this meeting waits to be transcribed again.
    public let isTranscribingAgain: Bool

    public static let notTranscribedText = "Not transcribed"

    public init(id: String, folderName: String, title: String, context: MeetingContext?, startedAt: Date?,
                durationText: String, hasTranscript: Bool, hasNotes: Bool,
                hasAudio: Bool = false, hasTranscriptionJob: Bool = false,
                canTranscribeAgain: Bool = false, isTranscribingAgain: Bool = false) {
        self.id = id
        self.folderName = folderName
        self.title = title
        self.context = context
        self.startedAt = startedAt
        self.durationText = durationText
        self.hasTranscript = hasTranscript
        self.hasNotes = hasNotes
        self.hasAudio = hasAudio
        self.hasTranscriptionJob = hasTranscriptionJob
        self.canTranscribeAgain = canTranscribeAgain
        self.isTranscribingAgain = isTranscribingAgain
    }

    /// Scan order (newest first), entries of `section` only.
    public static func rows(from scan: LibraryScan, section: MacLibrarySection,
                            survey: MacTranscribeAgainSurvey = .empty) -> [MacLibraryRow] {
        scan.entries.filter { section.contains($0) }.map { entry in
            let key = MacMeetingsLocation.key(for: entry)
            return MacLibraryRow(
                id: key, folderName: entry.folder.name,
                title: entry.title ?? entry.folder.name, context: entry.context, startedAt: entry.startedAt,
                durationText: entry.durationSeconds.map { RecordingTimeText.elapsed($0) } ?? "",
                hasTranscript: entry.hasTranscript, hasNotes: entry.hasNotes,
                hasAudio: entry.hasAudio, hasTranscriptionJob: entry.hasTranscriptionJob,
                canTranscribeAgain: survey.offered.contains(key),
                isTranscribingAgain: survey.requested.contains(key))
        }
    }

    /// hasTranscript && !isTranscribingAgain
    public var canSummarize: Bool { hasTranscript && !isTranscribingAgain }

    /// MeetingAudioRemoval.isOffered(...) && !isTranscribingAgain
    public func offersDeleteRecording(transcriptionInFlight: Bool) -> Bool {
        MeetingAudioRemoval.isOffered(hasTranscript: hasTranscript, hasAudio: hasAudio,
                                      hasTranscriptionJob: hasTranscriptionJob,
                                      transcriptionInFlight: transcriptionInFlight) && !isTranscribingAgain
    }

    private enum Line { case transcription(TranscriptionStatus), summary(SummaryStatus), plain(String) }

    private func line(transcription shown: TranscriptionStatus?, summary: SummaryStatus) -> Line {
        let transcription = MacTranscribeAgain.displayedStatus(shown, isRequested: isTranscribingAgain)
        if let transcription {
            switch transcription {
            case .notNeeded, .done: break
            default: return .transcription(transcription)
            }
        }
        if summary != SummaryStatus.none { return .summary(summary) }
        if !hasTranscript { return .plain(Self.notTranscribedText) }
        if hasNotes { return .plain("Summarized") }
        return .plain("")
    }

    /// The row's one status line (first rule wins).
    public func statusText(transcription: TranscriptionStatus?, summary: SummaryStatus) -> String {
        switch line(transcription: transcription, summary: summary) {
        case .transcription(let status): return status.text(for: .mac)
        case .summary(let status): return status.text(for: .mac)
        case .plain(let text): return text
        }
    }

    /// True when the line comes from a .failed status.
    public func statusIsFailure(transcription: TranscriptionStatus?, summary: SummaryStatus) -> Bool {
        switch line(transcription: transcription, summary: summary) {
        case .transcription(let status): return status.canRetry
        case .summary(let status): return status.isFailure
        case .plain: return false
        }
    }
}
