import Foundation

/// One folder the library scans, with the context its meetings get.
public struct LibraryLocation: Sendable, Equatable {
    public let url: URL
    public let context: MeetingContext?
    /// True for a meetings folder's own entries: its business/ and personal/
    /// subfolders are passed over there, because they are scanned as locations.
    public let isRoot: Bool
    /// nil: the meetings folder itself. "business" or "personal": a standard
    /// folder. "business@<id>" or "personal@<id>": a folder the user chose.
    public let locationKey: String?

    /// A nil `locationKey` with a context is the context's standard folder.
    public init(url: URL, context: MeetingContext?, isRoot: Bool, locationKey: String? = nil) {
        self.url = url
        self.context = context
        self.isRoot = isRoot
        self.locationKey = locationKey ?? context?.rawValue
    }

    /// locationKey, or "" for the meetings folder itself.
    public var id: String { locationKey ?? "" }
}

public struct LibraryAudioFile: Sendable, Equatable {
    public let url: URL
    /// "far_remote", "near_me" or "monitor_stereo".
    public let baseName: String
    /// "wav" or "flac".
    public let fileExtension: String
    public let bytes: Int64
    /// Content modification time, symlinks followed; nil when unknown.
    public let modifiedAt: Date?

    public init(url: URL, baseName: String, fileExtension: String, bytes: Int64, modifiedAt: Date?) {
        self.url = url
        self.baseName = baseName
        self.fileExtension = fileExtension
        self.bytes = bytes
        self.modifiedAt = modifiedAt
    }

    /// far_remote or near_me, as channel_audio counts them.
    public var isChannelAudio: Bool { baseName == "far_remote" || baseName == "near_me" }
}

public struct LibraryEntry: Sendable, Equatable, Identifiable {
    public let folder: MeetingFolder
    public let context: MeetingContext?
    /// meeting.json title stripped of Python whitespace; nil when missing,
    /// empty, not a string, or the record is unreadable.
    public let title: String?
    /// meeting.json started_at, else the folder name's stamp in the scan's
    /// time zone, else nil.
    public let startedAt: Date?
    /// nil when there is no readable meeting.json.
    public let mode: MeetingMode?
    public let durationSeconds: Double?
    public let hasRecord: Bool
    public let hasEnded: Bool
    /// Set when meeting.json exists and cannot be used. Never holds content.
    public let recordProblem: MeetingFolderError?
    public let hasTranscript: Bool
    public let hasNotes: Bool
    public let audioFiles: [LibraryAudioFile]
    public let isIgnored: Bool
    public let hasTranscriptionJob: Bool
    public let hasSummaryJob: Bool
    /// meeting.json's "context" (MeetingRecord.context); nil without a readable record.
    public let recordContext: MeetingContext?
    /// The key of the location the meeting is in (LibraryLocation.locationKey).
    public let locationKey: String?

    public init(folder: MeetingFolder, context: MeetingContext?, title: String?, startedAt: Date?,
                mode: MeetingMode?, durationSeconds: Double?, hasRecord: Bool, hasEnded: Bool,
                recordProblem: MeetingFolderError?, hasTranscript: Bool, hasNotes: Bool,
                audioFiles: [LibraryAudioFile], isIgnored: Bool,
                hasTranscriptionJob: Bool, hasSummaryJob: Bool,
                recordContext: MeetingContext? = nil, locationKey: String? = nil) {
        self.folder = folder
        self.context = context
        self.title = title
        self.startedAt = startedAt
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.hasRecord = hasRecord
        self.hasEnded = hasEnded
        self.recordProblem = recordProblem
        self.hasTranscript = hasTranscript
        self.hasNotes = hasNotes
        self.audioFiles = audioFiles
        self.isIgnored = isIgnored
        self.hasTranscriptionJob = hasTranscriptionJob
        self.hasSummaryJob = hasSummaryJob
        self.recordContext = recordContext
        self.locationKey = locationKey ?? context?.rawValue
    }

    /// The folder's standardized path.
    public var id: String { folder.url.standardizedFileURL.path }
    /// Sum of every audio file's bytes (the CLI list's size column).
    public var audioBytes: Int64 { audioFiles.reduce(0) { $0 + $1.bytes } }
    /// Channel audio files of at least LibraryPending.minimumAudioBytes.
    public var usableChannelAudio: [LibraryAudioFile] {
        audioFiles.filter { $0.isChannelAudio && $0.bytes >= LibraryPending.minimumAudioBytes }
    }
    /// Any channel audio file, any size.
    public var hasAudio: Bool { audioFiles.contains { $0.isChannelAudio } }
}

public struct LibraryProblem: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: Sendable, Equatable {
        /// A location that is missing, is not a folder, or cannot be listed.
        case locationUnreadable
        /// A folder in a location with none of the files that make a meeting.
        case notAMeeting
        /// A file in a meeting that cannot be used. `reason` never holds content.
        case unreadable(file: String, reason: String)
    }

    public let url: URL
    public let kind: Kind

    public init(url: URL, kind: Kind) {
        self.url = url
        self.kind = kind
    }

    public var description: String {
        let name = url.standardizedFileURL.lastPathComponent
        switch kind {
        case .locationUnreadable: return "\(url.standardizedFileURL.path): cannot be read"
        case .notAMeeting: return "\(name): not a meeting folder"
        case .unreadable(let file, let reason): return "\(name): \(file) cannot be used: \(reason)"
        }
    }
}
