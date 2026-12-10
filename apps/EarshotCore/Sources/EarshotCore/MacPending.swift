import Foundation

/// What a pending row offers.
public struct MacPendingRowActions: Sendable, Equatable {
    public let transcribe: Bool, ignore: Bool, stopIgnoring: Bool, delete: Bool

    public init(transcribe: Bool, ignore: Bool, stopIgnoring: Bool, delete: Bool) {
        self.transcribe = transcribe
        self.ignore = ignore
        self.stopIgnoring = stopIgnoring
        self.delete = delete
    }
}

/// One meeting with channel audio and no transcript, as the retired command-line tool listed it.
public struct MacPendingRow: Sendable, Equatable, Identifiable {
    /// MacMeetingsLocation.key
    public let id: String
    /// entry.title, else the folder name. User text; show verbatim.
    public let title: String
    public let context: MeetingContext?
    public let startedAt: Date?
    /// RecordingTimeText.elapsed, or "Length unknown".
    public let lengthText: String
    /// "<n> MB" of the channel audio.
    public let sizeText: String
    /// "Call" or "In person".
    public let modeText: String
    public let isIgnored: Bool

    public static let lengthUnknownText = "Length unknown"

    public init(id: String, title: String, context: MeetingContext?, startedAt: Date?, lengthText: String,
                sizeText: String, modeText: String, isIgnored: Bool) {
        self.id = id
        self.title = title
        self.context = context
        self.startedAt = startedAt
        self.lengthText = lengthText
        self.sizeText = sizeText
        self.modeText = modeText
        self.isIgnored = isIgnored
    }

    /// "<n> MB": bytes / 1,000,000 rounded half to even, as the CLI prints it.
    public static func sizeText(bytes: Int64) -> String {
        let megabytes = Int64((Double(bytes) / 1e6).rounded(.toNearestOrEven))
        return "\(megabytes) MB"
    }

    /// "" for nil and .notNeeded; "Ignored" when isIgnored; else the status in the Mac's wording.
    public func statusText(transcription: TranscriptionStatus?) -> String {
        if isIgnored { return "Ignored" }
        guard let transcription, transcription != .notNeeded else { return "" }
        return transcription.text(for: .mac)
    }

    /// First rule wins: ignored rows offer Stop Ignoring and Delete; a row
    /// being uploaded, waited for or transcribed offers nothing; the rest
    /// offer Transcribe, Ignore and Delete.
    public func actions(transcription: TranscriptionStatus?) -> MacPendingRowActions {
        if isIgnored {
            return MacPendingRowActions(transcribe: false, ignore: false, stopIgnoring: true, delete: true)
        }
        switch transcription {
        case .uploading?, .waiting?, .transcribing?:
            return MacPendingRowActions(transcribe: false, ignore: false, stopIgnoring: false, delete: false)
        default:
            return MacPendingRowActions(transcribe: true, ignore: true, stopIgnoring: false, delete: true)
        }
    }
}

public struct MacPendingList: Sendable, Equatable {
    public let rows: [MacPendingRow]
    public let hiddenIgnoredCount: Int

    public static let emptyText = "Nothing pending. Every recording with audio has a transcript."

    public init(rows: [MacPendingRow], hiddenIgnoredCount: Int) {
        self.rows = rows
        self.hiddenIgnoredCount = hiddenIgnoredCount
    }

    /// Rows that are not ignored.
    public var pendingCount: Int { rows.filter { !$0.isIgnored }.count }

    /// "" when 0; "1 ignored recording hidden." or "N ignored recordings hidden."
    public var hiddenText: String {
        switch hiddenIgnoredCount {
        case ..<1: return ""
        case 1: return "1 ignored recording hidden."
        default: return "\(hiddenIgnoredCount) ignored recordings hidden."
        }
    }

    /// LibraryPending.select over the scan, in its order, with no live recording.
    public static func make(from scan: LibraryScan, now: Date, includeIgnored: Bool) -> MacPendingList {
        let selected = LibraryPending.select(from: scan.entries, now: now, includeIgnored: includeIgnored,
                                             recording: [])
        let rows = selected.meetings.map { meeting in
            MacPendingRow(
                id: MacMeetingsLocation.key(for: meeting.entry),
                title: meeting.entry.title ?? meeting.entry.folder.name,
                context: meeting.entry.context, startedAt: meeting.entry.startedAt,
                lengthText: meeting.durationSeconds.map { RecordingTimeText.elapsed($0) }
                    ?? MacPendingRow.lengthUnknownText,
                sizeText: MacPendingRow.sizeText(bytes: meeting.audioBytes),
                modeText: meeting.mode == .inPerson ? "In person" : "Call",
                isIgnored: meeting.isIgnored)
        }
        return MacPendingList(rows: rows, hiddenIgnoredCount: selected.hiddenIgnoredCount)
    }
}

public enum MacPendingError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed, alreadyTranscribed,
         noAudio, ignored, couldNotIgnore, couldNotStopIgnoring

    public var message: String {
        switch self {
        case .notFound: return "This meeting is no longer in the meetings folder."
        case .stillRecording: return "This meeting is still being recorded. Try again when the recording has stopped."
        case .beingDelivered:
            return "\(AppName.display) is still moving this recording into the meetings folder. Try again in a moment."
        case .beingTranscribed: return "This meeting is being transcribed. Try again when it is finished."
        case .alreadyTranscribed: return "This meeting already has a transcript."
        case .noAudio: return "This meeting has no recording to transcribe."
        case .ignored: return "This meeting is ignored. Click Stop Ignoring first."
        case .couldNotIgnore: return "\(AppName.display) could not mark this meeting as ignored."
        case .couldNotStopIgnoring: return "\(AppName.display) could not stop ignoring this meeting."
        }
    }
}

/// Transcribe, Ignore and Stop Ignoring for a pending meeting, with every
/// refusal. The app only calls it.
public struct MacPendingActions: Sendable {
    private let layout: MeetingsLayout
    private let staging: MacRecordingStaging
    private let timeZone: TimeZone
    private let clock: any Clock
    private let transcriber: MacTranscriber

    /// The meetings folder with the standard business/ and personal/.
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber) {
        self.init(layout: .standard(root), staging: staging, timeZone: timeZone, clock: clock,
                  transcriber: transcriber)
    }

    public init(layout: MeetingsLayout, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber) {
        self.layout = layout
        self.staging = staging
        self.timeZone = timeZone
        self.clock = clock
        self.transcriber = transcriber
    }

    private func entry(_ folder: MeetingFolder, parsed: MacMeetingKey) -> LibraryEntry? {
        MeetingLibrary(layout: layout, timeZone: timeZone)
            .entry(for: folder.url, context: parsed.context, locationKey: parsed.locationKey).0
    }

    /// Refusals shared by Transcribe and Ignore: folder gone, unfinished, CLI still recording.
    private func recordingRefusal(_ folder: MeetingFolder, parsed: MacMeetingKey) -> MacPendingError? {
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        guard let entry = entry(folder, parsed: parsed) else { return .notFound }
        if LibraryPending.isStillRecording(entry, now: clock.now(), recording: []) { return .stillRecording }
        return nil
    }

    /// Refusal or nil, reading only the disk: not found, unfinished, the CLI
    /// recording, being delivered, has a transcript, ignored, no audio.
    public func transcribeRefusal(key: String) -> MacPendingError? {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { return .notFound }
        if let refusal = recordingRefusal(folder, parsed: parsed) { return refusal }
        guard let entry = entry(folder, parsed: parsed) else { return .notFound }
        if RecordingDelivery.isDelivering(folderName: parsed.name, locationKey: parsed.locationKey,
                                          staging: staging) {
            return .beingDelivered
        }
        if entry.hasTranscript { return .alreadyTranscribed }
        if entry.isIgnored { return .ignored }
        if entry.usableChannelAudio.isEmpty { return .noAudio }
        return nil
    }

    public func transcribe(key: String) async throws {
        if let refusal = transcribeRefusal(key: key) { throw refusal }
        await transcriber.transcribe(id: key)
    }

    public func ignore(key: String) async throws {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { throw MacPendingError.notFound }
        if let refusal = recordingRefusal(folder, parsed: parsed) { throw refusal }
        guard await transcriber.reserveForDeletion(id: key) else { throw MacPendingError.beingTranscribed }
        await transcriber.withdraw(id: key)
        do {
            try folder.markIgnored()
        } catch {
            await transcriber.endReservation(id: key)
            throw MacPendingError.couldNotIgnore
        }
        await transcriber.endReservation(id: key)
    }

    public func stopIgnoring(key: String) throws {
        guard let folder = MacMeetingsLocation.folder(key: key, in: layout) else { throw MacPendingError.notFound }
        do {
            try folder.clearIgnored()
        } catch {
            throw MacPendingError.couldNotStopIgnoring
        }
    }
}
