import Foundation

public struct LibraryScan: Sendable, Equatable {
    /// Newest first.
    public let entries: [LibraryEntry]
    /// In the order found.
    public let problems: [LibraryProblem]
    /// For each location that was listed, by LibraryLocation.id, the number of
    /// meetings found there (zero included). A location that is missing or
    /// cannot be listed is absent.
    public let listedCounts: [String: Int]

    public init(entries: [LibraryEntry], problems: [LibraryProblem], listedCounts: [String: Int] = [:]) {
        self.entries = entries
        self.problems = problems
        self.listedCounts = listedCounts
    }
}

public struct MeetingLibrary: Sendable {
    public let roots: [MeetingsRoot]
    /// What a scan lists, in order.
    public let locations: [LibraryLocation]
    /// For dates in folder names.
    public let timeZone: TimeZone

    /// For each root in order: the root itself, then business/, then personal/.
    public init(roots: [MeetingsRoot], timeZone: TimeZone) {
        self.roots = roots
        self.locations = roots.flatMap { root in
            [LibraryLocation(url: root.url, context: nil, isRoot: true),
             LibraryLocation(url: root.folder(for: .business), context: .business, isRoot: false),
             LibraryLocation(url: root.folder(for: .personal), context: .personal, isRoot: false)]
        }
        self.timeZone = timeZone
    }

    public init(locations: [LibraryLocation], timeZone: TimeZone) {
        self.roots = []
        self.locations = locations
        self.timeZone = timeZone
    }

    /// Scans `layout.locations`.
    public init(layout: MeetingsLayout, timeZone: TimeZone) {
        self.init(locations: layout.locations, timeZone: timeZone)
    }

    /// The "is a meeting" rule of meetings.py.
    public static let meetingMarkerFiles = ["meeting.json", "transcript.json",
                                            "far_remote.wav", "far_remote.flac"]

    private static let audioBaseNames = ["far_remote", "near_me", "monitor_stereo"]
    private static let audioExtensions = ["wav", "flac"]

    // MARK: Ordering

    private static func scalarsPrecede(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars) { $0.value < $1.value }
    }

    /// startedAt descending (nil last), then folder name descending (by
    /// Unicode scalars), then path.
    public static func newestFirst(_ a: LibraryEntry, _ b: LibraryEntry) -> Bool {
        switch (a.startedAt, b.startedAt) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        if a.folder.name != b.folder.name { return scalarsPrecede(b.folder.name, a.folder.name) }
        return scalarsPrecede(a.id, b.id)
    }

    // MARK: Scan

    /// `isCancelled` is asked before each location and each folder; when it
    /// says true the scan throws CancellationError. Nothing else throws.
    public func scan(isCancelled: () -> Bool = { Task.isCancelled }) throws -> LibraryScan {
        var entries: [LibraryEntry] = []
        var problems: [LibraryProblem] = []
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        let fm = FileManager.default
        for location in locations {
            if isCancelled() { throw CancellationError() }
            var isDirectory: ObjCBool = false
            let exists = fm.fileExists(atPath: location.url.path, isDirectory: &isDirectory)
            guard exists else {
                if location.isRoot { problems.append(LibraryProblem(url: location.url, kind: .locationUnreadable)) }
                continue
            }
            guard isDirectory.boolValue, let listed = try? fm.contentsOfDirectory(atPath: location.url.path) else {
                problems.append(LibraryProblem(url: location.url, kind: .locationUnreadable))
                continue
            }
            counts[location.id] = 0
            for name in listed.sorted(by: Self.scalarsPrecede) {
                if name.hasPrefix(".") { continue }
                if location.isRoot, name == "business" || name == "personal" { continue }
                if isCancelled() { throw CancellationError() }
                let url = location.url.appendingPathComponent(name, isDirectory: true)
                var childIsDirectory: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &childIsDirectory),
                      childIsDirectory.boolValue else { continue }
                guard seen.insert(url.standardizedFileURL.path).inserted else { continue }
                switch inspect(url, context: location.context, locationKey: location.locationKey) {
                case .entry(let entry, let found):
                    entries.append(entry)
                    counts[location.id, default: 0] += 1
                    problems.append(contentsOf: found)
                case .notAMeeting:
                    problems.append(LibraryProblem(url: url, kind: .notAMeeting))
                case .gone:
                    break
                }
            }
        }
        entries.sort(by: Self.newestFirst)
        return LibraryScan(entries: entries, problems: problems, listedCounts: counts)
    }

    /// The entry for one folder, as a scan would make it. nil, with the
    /// problem, when it is not a meeting or not a folder.
    public func entry(for folder: URL, context: MeetingContext?,
                      locationKey: String? = nil) -> (LibraryEntry?, LibraryProblem?) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return (nil, LibraryProblem(url: folder, kind: .notAMeeting))
        }
        switch inspect(folder, context: context, locationKey: locationKey) {
        case .entry(let entry, let problems): return (entry, problems.first)
        case .notAMeeting, .gone: return (nil, LibraryProblem(url: folder, kind: .notAMeeting))
        }
    }

    // MARK: One folder

    private enum Inspection {
        case entry(LibraryEntry, [LibraryProblem])
        case notAMeeting
        case gone
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private func inspect(_ url: URL, context: MeetingContext?, locationKey: String?) -> Inspection {
        guard let listed = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return .gone }
        let names = Set(listed)
        let folder = MeetingFolder(url: url)
        func isFile(_ name: String) -> Bool { names.contains(name) && Self.isFile(url.appendingPathComponent(name)) }

        guard Self.meetingMarkerFiles.contains(where: isFile) else { return .notAMeeting }

        var problems: [LibraryProblem] = []
        var audio: [LibraryAudioFile] = []
        for base in Self.audioBaseNames {
            for ext in Self.audioExtensions {
                let name = "\(base).\(ext)"
                guard isFile(name) else { continue }
                let fileURL = url.appendingPathComponent(name)
                let attributes = try? FileManager.default.attributesOfItem(
                    atPath: fileURL.resolvingSymlinksInPath().path)
                let bytes = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                let modified = attributes?[.modificationDate] as? Date
                audio.append(LibraryAudioFile(url: fileURL, baseName: base, fileExtension: ext,
                                              bytes: bytes, modifiedAt: modified))
            }
        }

        let hasRecord = isFile(MeetingFolder.recordFileName)
        var record: MeetingRecord?
        var recordProblem: MeetingFolderError?
        if hasRecord {
            do {
                record = try folder.readRecord()
            } catch {
                let failure = (error as? MeetingFolderError)
                    ?? .unreadable(file: MeetingFolder.recordFileName, reason: "it could not be read")
                recordProblem = failure
                if case .unreadable(let file, let reason) = failure {
                    problems.append(LibraryProblem(url: url, kind: .unreadable(file: file, reason: reason)))
                } else {
                    problems.append(LibraryProblem(url: url, kind: .unreadable(
                        file: MeetingFolder.recordFileName, reason: failure.description)))
                }
            }
        }

        let title = record?.title.map(PythonText.strip).flatMap { $0.isEmpty ? nil : $0 }
        let startedAt = record?.startedAt ?? folder.parsedName?.date(in: timeZone)
        let hasEnded = !(record?.endedAtText ?? "").isEmpty

        var duration: Double?
        if let given = record?.durationSeconds, given.isFinite, given >= 0 {
            duration = given
        } else {
            let lengths = audio.filter {
                $0.isChannelAudio && $0.bytes >= LibraryPending.minimumAudioBytes
            }.compactMap { AudioHeader.durationSeconds(of: $0.url) }.filter { $0 > 0 }
            duration = lengths.max()
        }

        let entry = LibraryEntry(
            folder: folder, context: context, title: title, startedAt: startedAt,
            mode: record?.mode, durationSeconds: duration, hasRecord: hasRecord, hasEnded: hasEnded,
            recordProblem: recordProblem,
            hasTranscript: isFile(MeetingFolder.transcriptJSONFileName),
            hasNotes: isFile(MeetingFolder.notesFileName), audioFiles: audio,
            isIgnored: isFile(MeetingFolder.ignoreMarkerFileName),
            hasTranscriptionJob: isFile(MeetingJobStateFile.transcriptionFileName),
            hasSummaryJob: isFile(MeetingJobStateFile.summaryFileName),
            recordContext: record?.context, locationKey: locationKey)
        return .entry(entry, problems)
    }
}
