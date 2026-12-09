import Foundation

public enum MeetingEditError: Error, Sendable, Equatable, CaseIterable {
    case stillRecording, notFound, noRecord, emptyTitle, couldNotSave, couldNotDelete

    public var message: String {
        switch self {
        case .stillRecording: return "This recording is still being saved. Try again when it is finished."
        case .notFound: return "This meeting is no longer on this iPhone."
        case .noRecord: return "This meeting's details could not be read, so it cannot be renamed."
        case .emptyTitle: return "Enter a title."
        case .couldNotSave: return "\(AppName.display) could not save the new title."
        case .couldNotDelete: return "\(AppName.display) could not delete the meeting."
        }
    }
}

private func isDirectory(_ url: URL) -> Bool {
    var flag: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
}

public enum MeetingRename {
    /// U+0000 to U+001F removed, then Python whitespace stripped; nil when empty.
    public static func validated(_ raw: String) -> String? {
        var kept = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars where scalar.value >= 0x20 { kept.append(scalar) }
        let title = PythonText.strip(String(kept))
        return title.isEmpty ? nil : title
    }

    /// Rewrites meeting.json's title and nothing else; returns the stored title.
    @discardableResult
    public static func rename(_ folder: MeetingFolder, to raw: String) throws -> String {
        if RecordingFinisher.isUnfinished(folder) { throw MeetingEditError.stillRecording }
        if !isDirectory(folder.url) { throw MeetingEditError.notFound }
        guard let title = validated(raw) else { throw MeetingEditError.emptyTitle }
        var record: MeetingRecord
        do {
            guard let found = try folder.readRecord() else { throw MeetingEditError.noRecord }
            record = found
        } catch {
            throw MeetingEditError.noRecord
        }
        record.setTitle(title)
        do {
            try folder.writeRecord(record)
        } catch {
            throw MeetingEditError.couldNotSave
        }
        return title
    }
}

public enum MeetingDeletion {
    public static let leftoverPrefix = ".deleting-"

    /// .stillRecording when the recording is unfinished; .notFound when the folder is not a directory.
    public static func refusal(for folder: MeetingFolder) -> MeetingEditError? {
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if !isDirectory(folder.url) { return .notFound }
        return nil
    }

    /// Job ids in .earmark.json (channels far, near, call, then the rest in
    /// Unicode scalar order), then .earmark-summary.json's; only valid ids,
    /// each once, first position kept.
    public static func jobIDs(in folder: MeetingFolder) -> [JobID] {
        var ids: [JobID] = []
        func add(_ value: Any?) {
            guard let raw = value as? String, let id = JobID(raw), !ids.contains(id) else { return }
            ids.append(id)
        }
        if let data = try? Data(contentsOf: folder.fileURL(MeetingJobStateFile.transcriptionFileName)),
           let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let jobs = top["jobs"] as? [String: Any] {
            let first = [MeetingJobStateFile.farChannel, MeetingJobStateFile.nearChannel,
                         MeetingJobStateFile.callChannel]
            let rest = jobs.keys.filter { !first.contains($0) }.sorted {
                $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) { $0.value < $1.value }
            }
            for channel in first + rest {
                add((jobs[channel] as? [String: Any])?["job_id"])
            }
        }
        if let data = try? Data(contentsOf: folder.fileURL(MeetingJobStateFile.summaryFileName)),
           let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            add(top["job_id"])
        }
        return ids
    }

    /// Checks the refusals, queues the job ids, renames the folder to
    /// `.deleting-<UUID>` beside it (hidden, so it leaves the list at once) and
    /// removes it. Returns the queued ids. Sends nothing.
    @discardableResult
    public static func delete(_ folder: MeetingFolder, queue: EarmarkDeletionQueue) async throws -> [JobID] {
        if let refusal = refusal(for: folder) { throw refusal }
        let ids = jobIDs(in: folder)
        if !ids.isEmpty {
            do {
                try await queue.add(ids)
            } catch {
                throw MeetingEditError.couldNotDelete
            }
        }
        let parent = folder.url.deletingLastPathComponent()
        let moved = parent.appendingPathComponent(leftoverPrefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.moveItem(at: folder.url, to: moved)
        } catch {
            throw MeetingEditError.couldNotDelete
        }
        try? FileManager.default.removeItem(at: moved)
        return ids
    }

    /// Removes every directory directly in `root` whose name starts with the prefix.
    public static func sweepLeftovers(in root: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix(leftoverPrefix) {
            let url = root.appendingPathComponent(name, isDirectory: true)
            if isDirectory(url) { try? fm.removeItem(at: url) }
        }
    }
}
