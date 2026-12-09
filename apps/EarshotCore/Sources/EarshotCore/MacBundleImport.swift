import Foundation

/// What a bundle holds, for the question "where should it go?".
public struct MacBundlePreview: Sendable, Equatable {
    /// url.lastPathComponent
    public let fileName: String
    public let folderName: String
    /// The record's title (Python-stripped, not empty), else the folder name. User text.
    public let title: String
    /// The record's started_at, else the folder name's date in the importer's time zone.
    public let startedAt: Date?
    /// transcript.json or transcript.md is in the bundle.
    public let hasTranscript: Bool
    public let hasNotes: Bool
    public let hasAudio: Bool
    /// The bundle's meeting.json "context" (MeetingRecord.context).
    public let context: MeetingContext?

    public init(fileName: String, folderName: String, title: String, startedAt: Date?, hasTranscript: Bool,
                hasNotes: Bool, hasAudio: Bool, context: MeetingContext? = nil) {
        self.fileName = fileName
        self.folderName = folderName
        self.title = title
        self.startedAt = startedAt
        self.hasTranscript = hasTranscript
        self.hasNotes = hasNotes
        self.hasAudio = hasAudio
        self.context = context
    }
}

public struct MacBundleImported: Sendable, Equatable {
    /// MacMeetingsLocation.key(folderName:context:)
    public let key: String
    public let folderName: String
    /// The bundle's own folder name when the import took a numbered one.
    public let renamedFrom: String?

    public init(key: String, folderName: String, renamedFrom: String?) {
        self.key = key
        self.folderName = folderName
        self.renamedFrom = renamedFrom
    }
}

public enum MacBundleImportFailure: Error, Sendable, Equatable {
    case notABundleFile
    case unreadable
    /// Never .collision.
    case invalid(MeetingBundleError)
    case collision(existingName: String)
    case couldNotWrite
    /// The destination's current folder is one the user chose and it cannot be reached.
    case folderUnavailable(MeetingContext)

    public var message: String {
        switch self {
        case .notABundleFile:
            return "This is not a \(AppName.display) meeting file. Only .\(MeetingBundle.fileExtension) files can be imported."
        case .unreadable:
            return "\(AppName.display) could not read this file."
        case .invalid(let error):
            return "\(AppName.display) could not import this file: " + error.description + ". Nothing was added to the library."
        case .collision(let name):
            return "A meeting named " + name + " is already in the library."
        case .couldNotWrite:
            return "\(AppName.display) could not add the meeting to the meetings folder. Nothing was added to the library."
        case .folderUnavailable(let context):
            return "The \(context.title) folder cannot be found. Reconnect its disk, or choose the folder again in Settings. Nothing was added to the library."
        }
    }

    /// True only for a collision.
    public var offersCopy: Bool {
        if case .collision = self { return true }
        return false
    }
}

/// Previews and imports a `.earshotmeeting` file into the meetings folder
/// through step 07's checks. The app only calls it.
public struct MacBundleImporter: Sendable {
    private let layout: MeetingsLayout
    private let timeZone: TimeZone

    /// The meetings folder with the standard business/ and personal/.
    public init(root: URL, timeZone: TimeZone) {
        self.init(layout: .standard(root), timeZone: timeZone)
    }

    public init(layout: MeetingsLayout, timeZone: TimeZone) {
        self.layout = layout
        self.timeZone = timeZone
    }

    /// A file URL whose extension, lowercased, is MeetingBundle.fileExtension.
    public static func isBundleFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == MeetingBundle.fileExtension
    }

    /// The destination the sheet starts on: the bundle's context when it names
    /// one, else the settings' default context.
    public static func defaultDestination(_ settings: EarshotSettings,
                                          bundleContext: MeetingContext? = nil) -> RecordingDestination {
        RecordingDestination(bundleContext ?? settings.defaultContext)
    }

    /// Every check of the import, writing nothing.
    public func preview(_ url: URL) -> Result<MacBundlePreview, MacBundleImportFailure> {
        guard Self.isBundleFile(url) else { return .failure(.notABundleFile) }
        let source: FileByteSource
        do {
            source = try FileByteSource(url: url)
        } catch {
            return .failure(.unreadable)
        }
        let contents: MeetingBundleContents
        do {
            contents = try MeetingBundle.inspect(source)
        } catch let error as MeetingBundleError {
            return .failure(Self.failure(for: error))
        } catch {
            return .failure(.unreadable)
        }
        let files = Set(contents.entries.map(\.file))
        let name = contents.folderName.description
        let title = contents.record.title.map { PythonText.strip($0) } ?? ""
        return .success(MacBundlePreview(
            fileName: url.lastPathComponent, folderName: name, title: title.isEmpty ? name : title,
            startedAt: contents.record.startedAt ?? contents.folderName.date(in: timeZone),
            hasTranscript: files.contains(.transcriptJSON) || files.contains(.transcriptMarkdown),
            hasNotes: files.contains(.notes), hasAudio: contents.hasAudio,
            context: contents.record.context))
    }

    /// Removes leftover import folders first, then imports. Nothing is
    /// written for a bundle that fails a check.
    public func importBundle(_ url: URL, to destination: RecordingDestination,
                             onCollision: MeetingBundleCollision) -> Result<MacBundleImported, MacBundleImportFailure> {
        guard Self.isBundleFile(url) else { return .failure(.notABundleFile) }
        Self.sweepImportLeftovers(in: layout)
        let target = layout.target(for: destination)
        guard case .folder(let parent, let locationKey, let create) = target else {
            if case .unavailable(let context) = target { return .failure(.folderUnavailable(context)) }
            return .failure(.couldNotWrite)
        }
        let source: FileByteSource
        do {
            source = try FileByteSource(url: url)
        } catch {
            return .failure(.unreadable)
        }
        do {
            // A standard folder, or the meetings folder, is made when missing as it always was.
            // A chosen folder is never made: missing means unplugged or deleted.
            if !create, let context = destination.context, !Self.isDirectory(parent) {
                return .failure(.folderUnavailable(context))
            }
            let imported = try MeetingBundle.importBundle(
                source, into: parent, createParent: create || destination.context == nil,
                collisionFolders: layout.locations.map(\.url), onCollision: onCollision)
            let name = imported.folder.name
            return .success(MacBundleImported(
                key: MacMeetingsLocation.key(folderName: name, locationKey: locationKey),
                folderName: name, renamedFrom: imported.renamedFrom))
        } catch let error as MeetingBundleError {
            return .failure(Self.failure(for: error))
        } catch {
            return .failure(.couldNotWrite)
        }
    }

    private static func failure(for error: MeetingBundleError) -> MacBundleImportFailure {
        if case .collision(let existing) = error { return .collision(existingName: existing.lastPathComponent) }
        return .invalid(error)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var flag: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
    }

    /// Removes directories named MeetingBundle.importStagingPrefix + "*"
    /// directly in `root`, root/business and root/personal. Nothing else.
    public static func sweepImportLeftovers(in root: URL) {
        sweepImportLeftovers(in: .standard(root))
    }

    /// The same in every reachable location of `layout`.
    public static func sweepImportLeftovers(in layout: MeetingsLayout) {
        let fm = FileManager.default
        for parent in layout.locations.map(\.url) {
            guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { continue }
            for name in names where name.hasPrefix(MeetingBundle.importStagingPrefix) {
                let url = parent.appendingPathComponent(name, isDirectory: true)
                let type = (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
                if type == .typeDirectory { try? fm.removeItem(at: url) }
            }
        }
    }
}
