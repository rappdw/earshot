import Foundation

public protocol FLACEncoding: Sendable {
    /// Encodes a 16 kHz mono 16-bit WAV into a new 16 kHz mono FLAC at
    /// `destination` (which does not exist yet). Returns the FLAC's frame
    /// count read back from the written file.
    func encodeFLAC(from wav: URL, to destination: URL) throws -> Int64
}

public enum RecordingFinishOutcome: Sendable, Equatable {
    case encoded(frames: Int64)
    case keptWAV(KeptWAVReason)
    /// No audio: the folder was removed.
    case discarded
    /// No marker: nothing to do.
    case alreadyFinished

    public enum KeptWAVReason: String, Sendable, CaseIterable { case encodeFailed, lengthMismatch, notARecording }
}

public struct RecoveredRecording: Sendable, Equatable {
    public let folderName: String
    /// nil: an I/O error left it for the next launch (marker kept).
    public let outcome: RecordingFinishOutcome?
    /// True when this run set ended_at (stop_reason "interrupted").
    public let wasCutShort: Bool

    public init(folderName: String, outcome: RecordingFinishOutcome?, wasCutShort: Bool) {
        self.folderName = folderName
        self.outcome = outcome
        self.wasCutShort = wasCutShort
    }
}

/// Turns a recording's capture WAV into the meeting's FLAC. Every step can be
/// repeated, so a kill at any point is finished at the next launch.
public enum RecordingFinisher {
    public static let markerFileName = ".earshot-recording"
    public static let flacFileName = "far_remote.flac"
    public static let temporaryFLACPrefix = ".far_remote.flac.tmp-"
    public static let frameTolerance: Int64 = 1_600

    /// The marker is a file.
    public static func isUnfinished(_ folder: MeetingFolder) -> Bool {
        isFile(folder.fileURL(markerFileName))
    }

    /// "<prefix><UUID>.flac" in the folder.
    public static func temporaryFLACURL(in folder: MeetingFolder) -> URL {
        folder.fileURL(temporaryFLACPrefix + UUID().uuidString + ".flac")
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Throws only I/O errors that leave the marker in place.
    public static func finish(_ folder: MeetingFolder, encoder: any FLACEncoding,
                              timeZone: TimeZone) throws -> RecordingFinishOutcome {
        try finishDetailed(folder, encoder: encoder, timeZone: timeZone).outcome
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func finishDetailed(_ folder: MeetingFolder, encoder: any FLACEncoding,
                                       timeZone: TimeZone) throws -> (outcome: RecordingFinishOutcome, cutShort: Bool) {
        let marker = folder.fileURL(markerFileName)
        guard isFile(marker) else { return (.alreadyFinished, false) }

        // A killed encode leaves a temporary file.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        for name in names where name.hasPrefix(temporaryFLACPrefix) {
            try remove(folder.fileURL(name))
        }

        let wav = folder.fileURL(MeetingRecorder.wavFileName)
        let flac = folder.fileURL(flacFileName)
        guard isFile(wav) else {
            guard isFile(flac) else {
                try FileManager.default.removeItem(at: folder.url)
                return (.discarded, false)
            }
            // Killed after the WAV was deleted.
            var frames: Int64 = 0
            if let record = try? folder.readRecord() {
                var files = record.files ?? MeetingRecord.Files(farRemote: flacFileName)
                if files.farRemote != flacFileName {
                    var updated = record
                    files.farRemote = flacFileName
                    updated.setFiles(files)
                    try folder.writeRecord(updated)
                }
                if let seconds = record.durationSeconds, seconds > 0 { frames = Int64(seconds * 16_000) }
            }
            try remove(marker)
            return (.encoded(frames: frames), false)
        }

        // Killed between creating the file and writing its header: nothing to keep.
        let wavSize = ((try? FileManager.default.attributesOfItem(atPath: wav.path))?[.size] as? NSNumber)?.int64Value
        if let wavSize, wavSize < Int64(WAVRecording.headerSize) {
            try FileManager.default.removeItem(at: folder.url)
            return (.discarded, false)
        }

        // Read before repair: repair writes the file and moves the date.
        let wavDate = modificationDate(wav)
        let frames: Int64
        do {
            frames = try WAVRecording.repair(wav)
        } catch WAVRecordingError.notARecording {
            try remove(marker)
            return (.keptWAV(.notARecording), false)
        }
        guard frames > 0 else {
            try FileManager.default.removeItem(at: folder.url)
            return (.discarded, false)
        }

        var cutShort = false
        let endedAt = wavDate ?? Date()
        let seconds = Int(frames / 16_000)
        let existing: MeetingRecord??
        do { existing = .some(try folder.readRecord()) } catch { existing = nil }
        switch existing {
        case .some(.some(var record)):
            if record.endedAtText == nil {
                record.setEnded(at: endedAt, durationSeconds: seconds, stopReason: RecordingStopReason.interrupted.rawValue,
                                timeZone: timeZone)
                try folder.writeRecord(record)
                cutShort = true
            }
        case .some(.none):
            let started = folder.parsedName?.date(in: timeZone) ?? endedAt
            let record = MeetingRecord.newRecording(
                title: nil, mode: .inPerson, profile: MeetingRecorder.profile, farDevice: "",
                nearDevice: nil, sampleRate: WAVRecording.sampleRate, farChannels: 1, nearChannels: nil,
                startedAt: started, endedAt: endedAt, durationSeconds: seconds,
                stopReason: RecordingStopReason.interrupted.rawValue,
                files: MeetingRecord.Files(farRemote: MeetingRecorder.wavFileName), timeZone: timeZone)
            try folder.writeRecord(record)
            cutShort = true
        case .none:
            break   // unreadable: never overwrite what cannot be parsed
        }

        let temporary = temporaryFLACURL(in: folder)
        let encoded: Int64
        do {
            encoded = try encoder.encodeFLAC(from: wav, to: temporary)
        } catch {
            try? remove(temporary)
            try remove(marker)
            return (.keptWAV(.encodeFailed), cutShort)
        }
        guard abs(encoded - frames) <= frameTolerance else {
            try? remove(temporary)
            try remove(marker)
            return (.keptWAV(.lengthMismatch), cutShort)
        }
        if rename(temporary.path, flac.path) != 0 {
            try? remove(temporary)
            throw CocoaError(.fileWriteUnknown)
        }
        if let record = try? folder.readRecord() {
            var updated = record
            updated.setFiles(MeetingRecord.Files(farRemote: flacFileName, nearMe: nil, monitorStereo: nil))
            try folder.writeRecord(updated)
        }
        try remove(wav)
        try remove(marker)
        return (.encoded(frames: frames), cutShort)
    }

    /// finish() for every non-hidden direct subfolder of root holding the
    /// marker, except `excluding` (a folder name). In name order.
    public static func recover(in root: URL, excluding: String?, encoder: any FLACEncoding,
                               timeZone: TimeZone) -> [RecoveredRecording] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
        var results: [RecoveredRecording] = []
        for name in names where !name.hasPrefix(".") && name != excluding {
            let folder = MeetingFolder(url: root.appendingPathComponent(name, isDirectory: true))
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue, isUnfinished(folder) else { continue }
            do {
                let result = try finishDetailed(folder, encoder: encoder, timeZone: timeZone)
                results.append(RecoveredRecording(folderName: name, outcome: result.outcome,
                                                  wasCutShort: result.cutShort))
            } catch {
                results.append(RecoveredRecording(folderName: name, outcome: nil, wasCutShort: false))
            }
        }
        return results
    }
}
