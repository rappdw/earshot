import Foundation

/// Why Delete Recording was refused or failed (DESIGN 4.14).
public enum AudioRemovalError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed, beingShared,
         noTranscript, noAudio, couldNotRemove

    public func message(for platform: AppPlatform) -> String {
        switch self {
        case .notFound:
            return platform == .mac ? "This meeting is no longer in the meetings folder."
                                    : "This meeting is no longer on this iPhone."
        case .stillRecording:
            return platform == .mac
                ? "This meeting is still being recorded. Try again when the recording has stopped."
                : "This recording is still being saved. Try again when it is finished."
        case .beingDelivered:
            return "\(AppName.display) is still moving this recording into the meetings folder. Try again in a moment."
        case .beingTranscribed:
            return "This meeting is being transcribed. Try again when it is finished."
        case .beingShared:
            return "This meeting is being shared. Try again when the share is finished."
        case .noTranscript:
            return "The recording is kept until the meeting has a transcript."
        case .noAudio:
            return "This meeting's audio was already removed."
        case .couldNotRemove:
            return "\(AppName.display) could not remove all of the recording's audio. Some of it may be left."
        }
    }
}

/// Removes a meeting's audio and nothing else (DESIGN 4.14).
public enum MeetingAudioRemoval {
    /// The menu rule: hasTranscript && hasAudio && !hasTranscriptionJob && !transcriptionInFlight.
    public static func isOffered(hasTranscript: Bool, hasAudio: Bool, hasTranscriptionJob: Bool,
                                 transcriptionInFlight: Bool) -> Bool {
        hasTranscript && hasAudio && !hasTranscriptionJob && !transcriptionInFlight
    }

    /// Read from disk, first failure wins: notFound, stillRecording, noTranscript,
    /// beingTranscribed (.earmark.json, then a Transcribe Again request), noAudio.
    public static func refusal(for folder: MeetingFolder) -> AudioRemovalError? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return .notFound }
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if !isFile(folder.fileURL(MeetingFolder.transcriptJSONFileName)) { return .noTranscript }
        if isFile(folder.fileURL(MeetingJobStateFile.transcriptionFileName)) { return .beingTranscribed }
        if isFile(folder.fileURL(MeetingFolder.transcribeAgainMarkerFileName)) { return .beingTranscribed }
        if MeetingAudio.find(.far, in: folder.url) == nil, MeetingAudio.find(.near, in: folder.url) == nil {
            return .noAudio
        }
        return nil
    }

    /// refusal(for:) first (thrown). Then removes every audio file the scan lists
    /// for the folder, trying each even after a failure. Returns the count removed;
    /// throws .couldNotRemove if any failed. Touches no other file.
    @discardableResult
    public static func removeAudio(_ folder: MeetingFolder, context: MeetingContext?, timeZone: TimeZone,
                                   removeFile: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) })
        throws -> Int {
        if let refusal = refusal(for: folder) { throw refusal }
        let parent = folder.url.deletingLastPathComponent()
        let (found, _) = MeetingLibrary(roots: [MeetingsRoot(url: parent)], timeZone: timeZone)
            .entry(for: folder.url, context: context)
        guard let entry = found else { throw AudioRemovalError.notFound }
        var removed = 0
        var failed = false
        for file in entry.audioFiles {
            do {
                try removeFile(file.url)
                removed += 1
            } catch {
                failed = true
            }
        }
        if failed { throw AudioRemovalError.couldNotRemove }
        return removed
    }

    public static let confirmationTitle = "Delete this recording?"
    public static let confirmButtonTitle = "Delete Recording"

    public static func confirmationMessage(for platform: AppPlatform) -> String {
        switch platform {
        case .iPhone:
            return "The audio is removed from this iPhone. The transcript, the summary and the meeting's details are kept."
        case .mac:
            return "The audio files are removed from the meeting folder. The transcript, the notes and meeting.json are kept. This cannot be undone."
        }
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
