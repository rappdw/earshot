import Foundation

/// Whether a Mac meeting offers Transcribe Again, is waiting for it, or neither.
public enum MacTranscribeAgainState: Sendable, Equatable {
    case notOffered, offered, requested

    /// Summarize is allowed unless requested.
    public var allowsSummarize: Bool { self != .requested }
}

/// The rule, the texts and the displayed status of Transcribe Again (DESIGN 4.16).
public enum MacTranscribeAgain {
    public static let menuTitle = "Transcribe Again\u{2026}"
    public static let buttonTitle = "Transcribe Again"
    public static let offeredText =
        "This transcript was made before \(AppName.display) transcribed calls from the mix, so some words may appear twice."
    public static let requestedText =
        "Transcribing again from the mix. The earlier transcript is shown until the new one is ready."
    public static let earlierSummaryText =
        "This summary was written from the earlier transcript. Click Summarize again to update it."

    /// The first matching line wins. `origin` is called at most once, last,
    /// and only when every other test passed (or the request file is there).
    public static func state(of entry: LibraryEntry,
                             origin: () -> TranscriptOrigin) -> MacTranscribeAgainState {
        if entry.folder.isTranscribeAgainRequested {
            return origin() == .mix ? .notOffered : .requested
        }
        if !entry.hasTranscript { return .notOffered }
        if entry.mode == .inPerson { return .notOffered }
        guard isCall(entry.folder) else { return .notOffered }
        if entry.hasTranscriptionJob { return .notOffered }
        return origin() == .earlier ? .offered : .notOffered
    }

    /// True when the folder's route is both channels (the mode taken as a call).
    static func isCall(_ folder: MeetingFolder) -> Bool {
        if case .call = MacTranscriptionRoute.choose(folder: folder, isInPerson: false, userName: nil) {
            return true
        }
        return false
    }

    /// A requested meeting with no status, or one that is not needed or done, is Waiting.
    public static func displayedStatus(_ status: TranscriptionStatus?,
                                       isRequested: Bool) -> TranscriptionStatus? {
        guard isRequested else { return status }
        switch status {
        case nil, .notNeeded?, .done?: return .waiting
        default: return status
        }
    }

    public static func confirmationTitle(titles: [String]) -> String {
        switch titles.count {
        case 0: return "Transcribe again?"
        case 1: return "Transcribe \u{201C}" + titles[0] + "\u{201D} again?"
        default: return "Transcribe \(titles.count) meetings again?"
        }
    }

    public static func confirmationMessage(count: Int, anyNotes: Bool) -> String {
        if count <= 1 {
            let base = "\(AppName.display) sends this call's two recordings to earmark again and makes a new transcript "
                + "from them mixed together, so words both recordings caught appear once. The current "
                + "transcript.json and transcript.md are kept in the meeting folder as earlier-transcript "
                + "copies, and the new transcript replaces them when it is ready. Until then the current "
                + "transcript is shown. Nothing is deleted. Changes made by hand to the transcript files "
                + "stay only in the copies."
            let notes = " The summary (notes.md) is kept as it is. It was written from the earlier "
                + "transcript, so click Summarize again afterwards."
            return anyNotes ? base + notes : base
        }
        let base = "\(AppName.display) sends each call's two recordings to earmark again, one call at a time, and makes "
            + "new transcripts from them mixed together, so words both recordings caught appear once. Each "
            + "meeting's current transcript.json and transcript.md are kept in its folder as "
            + "earlier-transcript copies, and the new transcript replaces them when it is ready. Until then "
            + "the current transcripts are shown. Nothing is deleted. Changes made by hand to the transcript "
            + "files stay only in the copies."
        let notes = " Summaries (notes.md) are kept as they are. They were written from the earlier "
            + "transcripts, so summarize those meetings again afterwards."
        return anyNotes ? base + notes : base
    }
}

/// Which meetings of a scan offer Transcribe Again, and which wait for it.
public struct MacTranscribeAgainSurvey: Sendable, Equatable {
    /// MacMeetingsLocation keys.
    public var offered: Set<String>
    public var requested: Set<String>

    public init(offered: Set<String> = [], requested: Set<String> = []) {
        self.offered = offered
        self.requested = requested
    }

    public static let empty = MacTranscribeAgainSurvey()

    /// `MacTranscribeAgain.state` for every entry. I/O: call off the main actor.
    public static func make(from scan: LibraryScan) -> MacTranscribeAgainSurvey {
        var survey = MacTranscribeAgainSurvey()
        for entry in scan.entries {
            let key = MacMeetingsLocation.key(for: entry)
            switch MacTranscribeAgain.state(of: entry, origin: { TranscriptOrigin.of(entry.folder) }) {
            case .offered: survey.offered.insert(key)
            case .requested: survey.requested.insert(key)
            case .notOffered: break
            }
        }
        return survey
    }

    public func state(forKey key: String) -> MacTranscribeAgainState {
        if requested.contains(key) { return .requested }
        if offered.contains(key) { return .offered }
        return .notOffered
    }

    /// The offered keys among `keys`, in the given order, each once.
    public func offeredKeys(_ keys: [String]) -> [String] {
        var seen = Set<String>()
        return keys.filter { offered.contains($0) && seen.insert($0).inserted }
    }
}

public enum MacTranscribeAgainError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, alreadyRequested, noTranscript, notACall,
         alreadyFromMix, unreadableTranscript, beingTranscribed, beingSummarized,
         couldNotKeep, couldNotStart

    public var message: String {
        switch self {
        case .notFound: return "This meeting is no longer in the meetings folder."
        case .stillRecording: return "This meeting is still being recorded. Try again when the recording has stopped."
        case .beingDelivered:
            return "\(AppName.display) is still moving this recording into the meetings folder. Try again in a moment."
        case .alreadyRequested: return "This meeting is already waiting to be transcribed again."
        case .noTranscript: return "This meeting has no transcript yet. Transcribe it from Pending."
        case .notACall: return "Only a call with both of its recordings can be transcribed again."
        case .alreadyFromMix: return "This meeting's transcript is already made from the mix."
        case .unreadableTranscript:
            return "This meeting's transcript could not be read, so \(AppName.display) did not change it."
        case .beingTranscribed: return "This meeting is being transcribed. Try again when it is finished."
        case .beingSummarized: return "This meeting is being summarized. Try again when it is finished."
        case .couldNotKeep: return "\(AppName.display) could not keep a copy of the transcript, so nothing was changed."
        case .couldNotStart:
            return "\(AppName.display) could not mark this meeting to be transcribed again. Its transcript was not changed."
        }
    }
}

public struct MacTranscribeAgainRefusal: Sendable, Equatable {
    public let key: String
    /// entry.title, else the folder name, else the key. User text.
    public let title: String
    public let error: MacTranscribeAgainError

    public init(key: String, title: String, error: MacTranscribeAgainError) {
        self.key = key
        self.title = title
        self.error = error
    }
}

public struct MacTranscribeAgainReport: Sendable, Equatable {
    /// In the order asked.
    public let requested: [String]
    public let refused: [MacTranscribeAgainRefusal]

    public init(requested: [String] = [], refused: [MacTranscribeAgainRefusal] = []) {
        self.requested = requested
        self.refused = refused
    }

    /// requested + refused.
    public var total: Int { requested.count + refused.count }

    /// nil when nothing was refused. One meeting asked: the refusal's message
    /// alone. Several: "Transcribing M of N meetings again." then one line per refusal.
    public var message: String? {
        if refused.isEmpty { return nil }
        if total == 1, let only = refused.first { return only.error.message }
        var lines = ["Transcribing \(requested.count) of \(total) meetings again."]
        for refusal in refused {
            lines.append("\u{201C}\(refusal.title)\u{201D}: \(refusal.error.message)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Asks for Transcribe Again: keeps the transcript, marks the meeting, and
/// runs a transcriber pass (DESIGN 4.16).
public struct MacTranscribeAgainActions: Sendable {
    private let layout: MeetingsLayout
    private let staging: MacRecordingStaging
    private let timeZone: TimeZone
    private let clock: any Clock
    private let transcriber: MacTranscriber
    private let summarizer: PhoneSummarizer

    /// The meetings folder with the standard business/ and personal/.
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer) {
        self.init(layout: .standard(root), staging: staging, timeZone: timeZone, clock: clock,
                  transcriber: transcriber, summarizer: summarizer)
    }

    public init(layout: MeetingsLayout, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer) {
        self.layout = layout
        self.staging = staging
        self.timeZone = timeZone
        self.clock = clock
        self.transcriber = transcriber
        self.summarizer = summarizer
    }

    private func entry(of folder: MeetingFolder, parsed: MacMeetingKey) -> LibraryEntry? {
        MeetingLibrary(layout: layout, timeZone: timeZone)
            .entry(for: folder.url, context: parsed.context, locationKey: parsed.locationKey).0
    }

    /// Disk only, in order: notFound, stillRecording (unfinished, or the CLI is recording), beingDelivered.
    public func refusal(key: String) -> MacTranscribeAgainError? {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { return .notFound }
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if let found = entry(of: folder, parsed: parsed),
           LibraryPending.isStillRecording(found, now: clock.now(), recording: []) {
            return .stillRecording
        }
        if RecordingDelivery.isDelivering(folderName: parsed.name, locationKey: parsed.locationKey,
                                          staging: staging) {
            return .beingDelivered
        }
        return nil
    }

    /// One meeting, no pass. Throws MacTranscribeAgainError.
    public func request(key: String) async throws {
        if let refusal = refusal(key: key) { throw refusal }
        guard await transcriber.reserveForDeletion(id: key) else { throw MacTranscribeAgainError.beingTranscribed }
        guard await summarizer.reserve(folderName: key) else {
            await transcriber.endReservation(id: key)
            throw MacTranscribeAgainError.beingSummarized
        }
        var failure: MacTranscribeAgainError?
        do {
            try keepAndMark(key: key)
        } catch let error as MacTranscribeAgainError {
            failure = error
        } catch {
            failure = .couldNotStart
        }
        await summarizer.endReservation(folderName: key)
        await transcriber.endReservation(id: key)
        if let failure { throw failure }
    }

    /// With both reservations held: the disk is read again, then the transcript
    /// is kept and the request file written.
    private func keepAndMark(key: String) throws {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout),
              let found = entry(of: folder, parsed: parsed) else { throw MacTranscribeAgainError.notFound }
        if folder.isTranscribeAgainRequested { throw MacTranscribeAgainError.alreadyRequested }
        if !found.hasTranscript { throw MacTranscribeAgainError.noTranscript }
        if found.mode == .inPerson || !MacTranscribeAgain.isCall(folder) { throw MacTranscribeAgainError.notACall }
        if found.hasTranscriptionJob { throw MacTranscribeAgainError.beingTranscribed }
        switch TranscriptOrigin.of(folder) {
        case .mix: throw MacTranscribeAgainError.alreadyFromMix
        case .unreadable: throw MacTranscribeAgainError.unreadableTranscript
        case .none: throw MacTranscribeAgainError.noTranscript
        case .earlier: break
        }
        do {
            try folder.keepTranscript()
        } catch {
            throw MacTranscribeAgainError.couldNotKeep
        }
        do {
            try folder.markTranscribeAgain()
        } catch {
            throw MacTranscribeAgainError.couldNotStart
        }
    }

    private func title(for key: String) -> String {
        guard let parsed = MacMeetingsLocation.parseKey(key) else { return key }
        if let folder = MacMeetingsLocation.folder(key: key, in: layout),
           let title = entry(of: folder, parsed: parsed)?.title, !title.isEmpty {
            return title
        }
        return parsed.name
    }

    /// Each key once (first position kept), one at a time; then one transcriber
    /// pass when at least one was requested. Never throws.
    public func request(keys: [String]) async -> MacTranscribeAgainReport {
        var seen = Set<String>()
        var requested: [String] = []
        var refused: [MacTranscribeAgainRefusal] = []
        for key in keys where seen.insert(key).inserted {
            let label = title(for: key)
            do {
                try await request(key: key)
                requested.append(key)
            } catch let error as MacTranscribeAgainError {
                refused.append(MacTranscribeAgainRefusal(key: key, title: label, error: error))
            } catch {
                refused.append(MacTranscribeAgainRefusal(key: key, title: label, error: .couldNotStart))
            }
        }
        if !requested.isEmpty { await transcriber.runPass() }
        return MacTranscribeAgainReport(requested: requested, refused: refused)
    }
}
