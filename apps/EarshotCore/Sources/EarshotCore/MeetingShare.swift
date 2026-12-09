import Foundation

public enum ShareFormat: String, Sendable, CaseIterable {
    /// "Send to SoundMargin on a Mac"
    case bundle
    /// "Share as text"
    case text
}

/// What the options sheet offers for one meeting. Reads files; writes nothing.
public struct MeetingShareChoices: Sendable, Equatable {
    /// .stillRecording or .notFound; when set, every other field is false.
    public let refusal: MeetingShareError?
    /// meeting.json is a file and MeetingBundle.isValidFolderName(folder.name).
    public let canSendBundle: Bool
    /// MeetingAudio.find(.far) or (.near) is non-nil.
    public let hasAudio: Bool
    /// transcript.json is a file, hasAudio is false and the meeting is not a link item.
    public let audioRemoved: Bool
    /// transcript.md or notes.md is a file.
    public let canShareText: Bool

    public init(refusal: MeetingShareError?, canSendBundle: Bool, hasAudio: Bool,
                audioRemoved: Bool, canShareText: Bool) {
        self.refusal = refusal
        self.canSendBundle = canSendBundle
        self.hasAudio = hasAudio
        self.audioRemoved = audioRemoved
        self.canShareText = canShareText
    }
}

public enum MeetingShareError: String, Error, Sendable, Equatable, CaseIterable {
    case stillRecording, notFound, noRecord, audioRemoved, nothingToShare, tooLarge, couldNotPrepare

    public var message: String {
        switch self {
        case .stillRecording: return "This recording is still being saved. Try again when it is finished."
        case .notFound: return "This meeting is no longer on this iPhone."
        case .noRecord: return "This meeting's details could not be read, so it cannot be sent to a Mac."
        case .audioRemoved: return "The audio of this meeting has been removed. Turn off Include audio to send the rest."
        case .nothingToShare: return "There is no transcript or summary to share yet."
        case .tooLarge: return "This meeting is too large to send. Turn off Include audio and try again."
        case .couldNotPrepare: return "\(AppName.display) could not prepare the file. Free some space and try again."
        }
    }
}

/// The files of one share, in one folder of their own.
public struct SharePackage: Sendable, Equatable {
    /// <outgoing>/<UUID>
    public let directory: URL
    /// The files handed to the share sheet, in order.
    public let files: [URL]

    public init(directory: URL, files: [URL]) {
        self.directory = directory
        self.files = files
    }
}

/// Fixed texts of the options sheet.
public enum MeetingShareText {
    public static let bundleTitle = "Send to \(AppName.display) on a Mac"
    public static let bundleDetail = "One file that \(AppName.display) on a Mac imports, with the transcript and the summary."
    public static let includeAudio = "Include audio"
    public static let textTitle = "Share as text"
    public static let textDetail = "The transcript and the summary as Markdown files."
    public static let noText = "There is no transcript or summary to share yet."
    public static let destinationNotice = "Choose AirDrop or Save to Files. Other apps can send it off this iPhone."
    public static let preparing = "Preparing the file"
}

public enum MeetingShare {
    public static let transcriptSuffix = "-transcript.md"
    public static let notesSuffix = "-notes.md"

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func hasChannelAudio(_ folder: MeetingFolder) -> Bool {
        MeetingAudio.find(.far, in: folder.url) != nil || MeetingAudio.find(.near, in: folder.url) != nil
    }

    private static func refusalOrNil(_ folder: MeetingFolder) -> MeetingShareError? {
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if !isDirectory(folder.url) { return .notFound }
        return nil
    }

    public static func choices(for folder: MeetingFolder) -> MeetingShareChoices {
        if let refusal = refusalOrNil(folder) {
            return MeetingShareChoices(refusal: refusal, canSendBundle: false, hasAudio: false,
                                       audioRemoved: false, canShareText: false)
        }
        let hasAudio = hasChannelAudio(folder)
        return MeetingShareChoices(
            refusal: nil,
            canSendBundle: isFile(folder.fileURL(MeetingFolder.recordFileName))
                && MeetingBundle.isValidFolderName(folder.name),
            hasAudio: hasAudio,
            audioRemoved: isFile(folder.fileURL(MeetingFolder.transcriptJSONFileName)) && !hasAudio
                && !(((try? folder.readRecord()) ?? nil)?.isLink ?? false),
            canShareText: isFile(folder.fileURL(MeetingFolder.transcriptMarkdownFileName))
                || isFile(folder.fileURL(MeetingFolder.notesFileName)))
    }

    /// Checks, then writes the share's files into a new <outgoing>/<UUID>
    /// folder. `protect` is called on `outgoing` after it is created, on the
    /// package folder before any file is written, and on the package folder
    /// again after the files are written. On any error the package folder is
    /// removed and a MeetingShareError is thrown.
    public static func prepare(_ folder: MeetingFolder, format: ShareFormat, includeAudio: Bool,
                               outgoing: URL, limits: MeetingBundleLimits = .standard,
                               protect: (URL) throws -> Void) throws -> SharePackage {
        if let refusal = refusalOrNil(folder) { throw refusal }
        switch format {
        case .bundle:
            guard isFile(folder.fileURL(MeetingFolder.recordFileName)),
                  MeetingBundle.isValidFolderName(folder.name) else { throw MeetingShareError.noRecord }
            if includeAudio && !hasChannelAudio(folder) { throw MeetingShareError.audioRemoved }
        case .text:
            guard isFile(folder.fileURL(MeetingFolder.transcriptMarkdownFileName))
                    || isFile(folder.fileURL(MeetingFolder.notesFileName)) else {
                throw MeetingShareError.nothingToShare
            }
        }

        let fm = FileManager.default
        let directory = outgoing.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var created = false
        do {
            try fm.createDirectory(at: outgoing, withIntermediateDirectories: true)
            try protect(outgoing)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            created = true
            try protect(directory)
            var files: [URL] = []
            switch format {
            case .bundle:
                let target = directory.appendingPathComponent(MeetingBundle.fileName(for: folder))
                try MeetingBundle.export(folder, includeAudio: includeAudio, to: target, limits: limits)
                files = [target]
            case .text:
                let pairs = [(MeetingFolder.transcriptMarkdownFileName, transcriptSuffix),
                             (MeetingFolder.notesFileName, notesSuffix)]
                for (source, suffix) in pairs where isFile(folder.fileURL(source)) {
                    let target = directory.appendingPathComponent(folder.name + suffix)
                    try fm.copyItem(at: folder.fileURL(source), to: target)
                    files.append(target)
                }
            }
            try protect(directory)
            return SharePackage(directory: directory, files: files)
        } catch {
            if created { try? fm.removeItem(at: directory) }
            throw mapped(error)
        }
    }

    private static func mapped(_ error: any Error) -> MeetingShareError {
        if let error = error as? MeetingShareError { return error }
        if let error = error as? MeetingBundleError {
            switch error {
            case .invalidFolderName, .missingRecord, .unreadableRecord: return .noRecord
            case .entryTooLarge, .totalTooLarge, .tooManyEntries: return .tooLarge
            default: return .couldNotPrepare
            }
        }
        return .couldNotPrepare
    }

    /// Removes package.directory; errors ignored.
    public static func remove(_ package: SharePackage) {
        try? FileManager.default.removeItem(at: package.directory)
    }

    /// Removes every entry inside `outgoing`; keeps `outgoing`; a missing folder is fine.
    public static func sweep(outgoing: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: outgoing.path) else { return }
        for name in names { try? fm.removeItem(at: outgoing.appendingPathComponent(name)) }
    }
}
