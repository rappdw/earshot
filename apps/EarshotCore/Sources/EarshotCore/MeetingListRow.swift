import Foundation

public enum MeetingRecorderState: String, Sendable, CaseIterable { case none, recording, saving }

/// One row of the phone's list, from a library scan.
public struct MeetingListRow: Sendable, Equatable, Identifiable {
    /// entry.id (the standardized path).
    public let id: String
    public let folderName: String
    /// entry.title, else the folder name.
    public let title: String
    public let startedAt: Date?
    /// RecordingTimeText.elapsed of the duration; "" when unknown.
    public let durationText: String
    public let recorderState: MeetingRecorderState
    public let hasTranscript: Bool
    public let hasNotes: Bool
    /// hasTranscript, recorderState == .none, no channel audio file, and not a link item.
    public let audioRemoved: Bool
    /// The folder has far_remote or near_me audio (any size).
    public let hasAudio: Bool
    /// The folder has a .earmark.json.
    public let hasTranscriptionJob: Bool
    /// The folder's context, else meeting.json's (entry.context ?? entry.recordContext).
    public let context: MeetingContext?
    /// The meeting is a link item (mode "link"): no recording, never any audio.
    public let isLink: Bool

    /// "Link" for a link item, else "".
    public var kindText: String { isLink ? LinkText.kind : "" }

    /// context?.title ?? "".
    public var contextText: String { context?.title ?? "" }

    public static let audioRemovedText = "Audio removed"

    public init(id: String, folderName: String, title: String, startedAt: Date?, durationText: String,
                recorderState: MeetingRecorderState, hasTranscript: Bool, hasNotes: Bool,
                audioRemoved: Bool = false, hasAudio: Bool = false, hasTranscriptionJob: Bool = false,
                context: MeetingContext? = nil, isLink: Bool = false) {
        self.id = id
        self.folderName = folderName
        self.title = title
        self.startedAt = startedAt
        self.durationText = durationText
        self.recorderState = recorderState
        self.hasTranscript = hasTranscript
        self.hasNotes = hasNotes
        self.audioRemoved = audioRemoved
        self.hasAudio = hasAudio
        self.hasTranscriptionJob = hasTranscriptionJob
        self.context = context
        self.isLink = isLink
    }

    /// "Recording", "Saving" or "".
    public var statusText: String {
        switch recorderState {
        case .none: return ""
        case .recording: return "Recording"
        case .saving: return "Saving"
        }
    }

    /// Rename, delete and the meeting screen are offered.
    public var canEdit: Bool { recorderState == .none }

    /// One row per scan entry, in the scan's order. The recorder state is
    /// .recording for `recordingFolder`, else .saving while the recording is
    /// unfinished, else .none.
    public static func rows(from scan: LibraryScan, recordingFolder: String?) -> [MeetingListRow] {
        scan.entries.map { entry in
            let name = entry.folder.name
            let state: MeetingRecorderState
            if let recordingFolder, recordingFolder == name {
                state = .recording
            } else if RecordingFinisher.isUnfinished(entry.folder) {
                state = .saving
            } else {
                state = .none
            }
            let isLink = entry.mode == .link
            return MeetingListRow(
                id: entry.id, folderName: name, title: entry.title ?? name, startedAt: entry.startedAt,
                durationText: entry.durationSeconds.map { RecordingTimeText.elapsed($0) } ?? "",
                recorderState: state, hasTranscript: entry.hasTranscript, hasNotes: entry.hasNotes,
                audioRemoved: entry.hasTranscript && state == .none && !entry.hasAudio && !isLink,
                hasAudio: entry.hasAudio, hasTranscriptionJob: entry.hasTranscriptionJob,
                context: entry.context ?? entry.recordContext, isLink: isLink)
        }
    }
}
