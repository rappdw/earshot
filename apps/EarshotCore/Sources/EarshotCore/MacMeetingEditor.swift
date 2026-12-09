import Foundation

/// Why a rename or a delete was refused or failed, on the Mac. A separate
/// enum from MeetingEditError, which the iPhone's tests pin.
public enum MacMeetingEditError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed,
         noRecord, emptyTitle, couldNotSave, couldNotDelete

    public var message: String {
        switch self {
        case .notFound: return "This meeting is no longer in the meetings folder."
        case .stillRecording: return "This meeting is still being recorded. Try again when the recording has stopped."
        case .beingDelivered:
            return "\(AppName.display) is still moving this recording into the meetings folder. Try again in a moment."
        case .beingTranscribed: return "This meeting is being transcribed. Try again when it is finished."
        case .noRecord: return "This meeting's details could not be read, so it cannot be renamed."
        case .emptyTitle: return "Enter a title."
        case .couldNotSave: return "\(AppName.display) could not save the new title."
        case .couldNotDelete: return "\(AppName.display) could not delete the meeting."
        }
    }

    /// The same-named case.
    public init(_ error: MeetingEditError) {
        switch error {
        case .stillRecording: self = .stillRecording
        case .notFound: self = .notFound
        case .noRecord: self = .noRecord
        case .emptyTitle: self = .emptyTitle
        case .couldNotSave: self = .couldNotSave
        case .couldNotDelete: self = .couldNotDelete
        }
    }
}

/// Rename and delete of a Mac meeting, with every refusal. The app only calls it.
public struct MacMeetingEditor: Sendable {
    private let layout: MeetingsLayout
    private let staging: MacRecordingStaging
    private let timeZone: TimeZone
    private let clock: any Clock
    private let transcriber: MacTranscriber
    private let summarizer: PhoneSummarizer
    private let deletions: EarmarkDeletionQueue

    /// The meetings folder with the standard business/ and personal/.
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer, deletions: EarmarkDeletionQueue) {
        self.init(layout: .standard(root), staging: staging, timeZone: timeZone, clock: clock,
                  transcriber: transcriber, summarizer: summarizer, deletions: deletions)
    }

    public init(layout: MeetingsLayout, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer, deletions: EarmarkDeletionQueue) {
        self.layout = layout
        self.staging = staging
        self.timeZone = timeZone
        self.clock = clock
        self.transcriber = transcriber
        self.summarizer = summarizer
        self.deletions = deletions
    }

    private func isStillRecording(_ folder: MeetingFolder, parsed: MacMeetingKey) -> Bool {
        let (entry, _) = MeetingLibrary(layout: layout, timeZone: timeZone)
            .entry(for: folder.url, context: parsed.context, locationKey: parsed.locationKey)
        guard let entry else { return false }
        return LibraryPending.isStillRecording(entry, now: clock.now(), recording: [])
    }

    /// Refusals that read only the disk, in order: not found, unfinished
    /// recording, the CLI still recording, being delivered.
    public func deletionRefusal(key: String) -> MacMeetingEditError? {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { return .notFound }
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if isStillRecording(folder, parsed: parsed) { return .stillRecording }
        if RecordingDelivery.isDelivering(folderName: parsed.name, locationKey: parsed.locationKey,
                                          staging: staging) {
            return .beingDelivered
        }
        return nil
    }

    /// Rewrites meeting.json's title only. Returns the stored title.
    @discardableResult
    public func rename(key: String, to title: String) throws -> String {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else {
            throw MacMeetingEditError.notFound
        }
        if isStillRecording(folder, parsed: parsed) { throw MacMeetingEditError.stillRecording }
        do {
            return try MeetingRename.rename(folder, to: title)
        } catch let error as MeetingEditError {
            throw MacMeetingEditError(error)
        } catch {
            throw MacMeetingEditError.couldNotSave
        }
    }

    /// Delete. Returns the queued job ids. The meeting is reserved with the
    /// transcriber for the whole delete, so no pass starts a job for it.
    @discardableResult
    public func delete(key: String) async throws -> [JobID] {
        if let refusal = deletionRefusal(key: key) { throw refusal }
        guard let folder = MacMeetingsLocation.folder(key: key, in: layout) else { throw MacMeetingEditError.notFound }
        guard await transcriber.reserveForDeletion(id: key) else { throw MacMeetingEditError.beingTranscribed }
        await summarizer.forget(folderName: key)
        let ids: [JobID]
        do {
            ids = try await MeetingDeletion.delete(folder, queue: deletions)
        } catch {
            await transcriber.endReservation(id: key)
            if let known = error as? MeetingEditError { throw MacMeetingEditError(known) }
            throw MacMeetingEditError.couldNotDelete
        }
        await transcriber.endReservation(id: key)
        return ids
    }

    /// Delete Recording (DESIGN 4.14). deletionRefusal(key:) mapped to
    /// AudioRemovalError, then the transcriber's reservation (or .beingTranscribed),
    /// then the audio is removed with the reservation held. The summarizer is not
    /// touched. Returns the number of files removed.
    @discardableResult
    public func deleteRecording(key: String) async throws -> Int {
        if let refusal = deletionRefusal(key: key) {
            switch refusal {
            case .stillRecording: throw AudioRemovalError.stillRecording
            case .beingDelivered: throw AudioRemovalError.beingDelivered
            default: throw AudioRemovalError.notFound
            }
        }
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { throw AudioRemovalError.notFound }
        guard await transcriber.reserveForDeletion(id: key) else { throw AudioRemovalError.beingTranscribed }
        do {
            let count = try MeetingAudioRemoval.removeAudio(folder, context: parsed.context, timeZone: timeZone)
            await transcriber.endReservation(id: key)
            return count
        } catch {
            await transcriber.endReservation(id: key)
            throw error
        }
    }
}
