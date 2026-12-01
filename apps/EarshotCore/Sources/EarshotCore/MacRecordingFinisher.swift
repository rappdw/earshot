import Foundation

public enum MacChannelOutcome: Sendable, Equatable {
    case encoded(frames: Int64)
    /// The FLAC already existed and the WAV was gone (killed after the rename).
    case alreadyEncoded
    case keptWAV(RecordingFinishOutcome.KeptWAVReason)
}

public enum MacFinishOutcome: Sendable, Equatable {
    case finished([MeetingChannel: MacChannelOutcome])
    /// A channel of the mode had no audio: the folder was removed.
    case discarded
    /// No marker: nothing to do.
    case alreadyFinished
}

public struct MacRecoveredRecording: Sendable, Equatable {
    public let destination: RecordingDestination
    public let folderName: String
    /// nil: an I/O error kept the marker.
    public let outcome: MacFinishOutcome?
    /// This run set ended_at.
    public let wasCutShort: Bool

    public init(destination: RecordingDestination, folderName: String, outcome: MacFinishOutcome?,
                wasCutShort: Bool) {
        self.destination = destination
        self.folderName = folderName
        self.outcome = outcome
        self.wasCutShort = wasCutShort
    }
}

/// Turns a Mac recording's capture WAVs into the meeting's FLACs. Every step
/// can be repeated, so a kill at any point is finished by the next run.
public enum MacRecordingFinisher {
    /// ".<base>.flac.tmp-" for the channel.
    public static func temporaryPrefix(_ channel: MeetingChannel) -> String {
        ".\(channel.audioBaseName).\(CaptureLayout.fileExtension).tmp-"
    }

    private enum Source {
        case audio(frames: Int64)
        case notARecording
        case flacOnly
        case empty
    }

    private enum RecordState {
        case readable(MeetingRecord)
        case absent
        case unreadable
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private static func attributes(_ url: URL) -> [FileAttributeKey: Any]? {
        try? FileManager.default.attributesOfItem(atPath: url.path)
    }

    /// Throws only I/O errors that leave the marker in place.
    /// `now` is the end time when no WAV modification date can be read.
    public static func finish(_ folder: MeetingFolder, encoder: any FLACEncoding,
                              timeZone: TimeZone, now: Date) throws -> MacFinishOutcome {
        try finishDetailed(folder, encoder: encoder, timeZone: timeZone, now: now).outcome
    }

    private static func finishDetailed(_ folder: MeetingFolder, encoder: any FLACEncoding, timeZone: TimeZone,
                                       now: Date) throws -> (outcome: MacFinishOutcome, cutShort: Bool) {
        let marker = folder.fileURL(RecordingFinisher.markerFileName)
        guard isFile(marker) else { return (.alreadyFinished, false) }

        // A killed encode leaves temporary files.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        for name in names {
            for channel in MeetingChannel.allCases where name.hasPrefix(temporaryPrefix(channel)) {
                try remove(folder.fileURL(name))
            }
        }

        var state: RecordState
        do {
            if let record = try folder.readRecord() { state = .readable(record) } else { state = .absent }
        } catch {
            state = .unreadable
        }

        func wavURL(_ channel: MeetingChannel) -> URL {
            folder.fileURL(CaptureTrack(channel: channel, source: .microphone).recordingFileName)
        }
        func flacURL(_ channel: MeetingChannel) -> URL {
            folder.fileURL(CaptureTrack(channel: channel, source: .microphone).fileName)
        }

        let expected: [MeetingChannel]
        if case .readable(let record) = state {
            expected = record.isInPerson ? [.far] : [.near, .far]
        } else {
            expected = MeetingChannel.allCases.filter { isFile(wavURL($0)) || isFile(flacURL($0)) }
        }

        var sources: [MeetingChannel: Source] = [:]
        var wavDates: [Date] = []
        for channel in expected {
            let wav = wavURL(channel)
            if isFile(wav), let size = (attributes(wav)?[.size] as? NSNumber)?.int64Value,
               size < Int64(WAVRecording.headerSize) {
                try remove(wav)
            }
            if isFile(wav) {
                // Read before repair: repair writes the file and moves the date.
                if let date = attributes(wav)?[.modificationDate] as? Date { wavDates.append(date) }
                do {
                    let frames = try WAVRecording.repair(wav)
                    if frames > 0 {
                        sources[channel] = .audio(frames: frames)
                    } else {
                        sources[channel] = isFile(flacURL(channel)) ? .flacOnly : Source.empty
                    }
                } catch WAVRecordingError.notARecording {
                    sources[channel] = .notARecording
                }
            } else {
                sources[channel] = isFile(flacURL(channel)) ? .flacOnly : Source.empty
            }
        }

        let missingAudio = expected.contains { channel in
            if case .empty = sources[channel] ?? Source.empty { return true }
            return false
        }
        if expected.isEmpty || missingAudio {
            try FileManager.default.removeItem(at: folder.url)
            return (.discarded, false)
        }

        func framesOf(_ channel: MeetingChannel) -> Int64 {
            if case .audio(let frames)? = sources[channel] { return frames }
            return 0
        }
        let maxFrames = expected.map(framesOf).max() ?? 0
        let seconds = Int(maxFrames / Int64(WAVRecording.sampleRate))
        let endedAt = wavDates.max() ?? now

        var cutShort = false
        switch state {
        case .readable(var record):
            if record.endedAtText == nil {
                record.setEnded(at: endedAt, durationSeconds: seconds,
                                stopReason: RecordingStopReason.interrupted.rawValue, timeZone: timeZone)
                try folder.writeRecord(record)
                cutShort = true
                state = .readable(record)
            }
        case .absent:
            let hasNear = sources[.near] != nil
            let started = folder.parsedName?.date(in: timeZone) ?? endedAt
            let record = MeetingRecord.newRecording(
                title: nil, mode: hasNear ? .call : .inPerson, profile: MacRecorder.profile,
                farDevice: "", nearDevice: hasNear ? "" : nil, sampleRate: WAVRecording.sampleRate,
                farChannels: 1, nearChannels: hasNear ? 1 : nil, startedAt: started, endedAt: endedAt,
                durationSeconds: seconds, stopReason: RecordingStopReason.interrupted.rawValue,
                files: MeetingRecord.Files(
                    farRemote: CaptureTrack(channel: .far, source: .microphone).recordingFileName,
                    nearMe: hasNear ? CaptureTrack(channel: .near, source: .microphone).recordingFileName : nil),
                timeZone: timeZone)
            try folder.writeRecord(record)
            cutShort = true
            state = .readable(record)
        case .unreadable:
            break   // never overwrite what cannot be parsed
        }

        var outcomes: [MeetingChannel: MacChannelOutcome] = [:]
        var finalNames: [MeetingChannel: String] = [:]
        var toDelete: [URL] = []
        for channel in expected {
            let track = CaptureTrack(channel: channel, source: .microphone)
            switch sources[channel] ?? Source.empty {
            case .audio(let frames):
                let temporary = folder.fileURL(temporaryPrefix(channel) + UUID().uuidString + ".flac")
                let encoded: Int64
                do {
                    encoded = try encoder.encodeFLAC(from: wavURL(channel), to: temporary)
                } catch {
                    try? remove(temporary)
                    outcomes[channel] = .keptWAV(.encodeFailed)
                    finalNames[channel] = track.recordingFileName
                    continue
                }
                guard abs(encoded - frames) <= RecordingFinisher.frameTolerance else {
                    try? remove(temporary)
                    outcomes[channel] = .keptWAV(.lengthMismatch)
                    finalNames[channel] = track.recordingFileName
                    continue
                }
                if rename(temporary.path, flacURL(channel).path) != 0 {
                    try? remove(temporary)
                    throw CocoaError(.fileWriteUnknown)
                }
                outcomes[channel] = .encoded(frames: frames)
                finalNames[channel] = track.fileName
                toDelete.append(wavURL(channel))
            case .notARecording:
                outcomes[channel] = .keptWAV(.notARecording)
                finalNames[channel] = track.recordingFileName
            case .flacOnly:
                outcomes[channel] = .alreadyEncoded
                finalNames[channel] = track.fileName
                toDelete.append(wavURL(channel))
            case .empty:
                break
            }
        }

        if case .readable(var record) = state, let far = finalNames[.far] {
            record.setFiles(MeetingRecord.Files(farRemote: far, nearMe: finalNames[.near], monitorStereo: nil))
            try folder.writeRecord(record)
        }
        for url in toDelete { try remove(url) }
        try remove(marker)
        return (.finished(outcomes), cutShort)
    }

    /// finish() for every non-hidden folder holding the marker under each of the
    /// staging's three destination folders, in (destination order, name) order.
    public static func recover(in staging: MacRecordingStaging, encoder: any FLACEncoding,
                               timeZone: TimeZone, now: Date) -> [MacRecoveredRecording] {
        var results: [MacRecoveredRecording] = []
        // A hidden folder from a start that was killed: nothing but its marker, no audio.
        let fm = FileManager.default
        for destination in RecordingDestination.allCases {
            let parent = staging.parent(for: destination)
            for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix(MacRecorder.newFolderPrefix) {
                let url = parent.appendingPathComponent(name, isDirectory: true)
                let inside = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
                if inside.allSatisfy({ $0.hasPrefix(RecordingFinisher.markerFileName) || $0.hasPrefix("." + RecordingFinisher.markerFileName) }) {
                    try? fm.removeItem(at: url)
                }
            }
        }
        for staged in staging.recordings() where !staged.isFinished {
            do {
                let result = try finishDetailed(staged.folder, encoder: encoder, timeZone: timeZone, now: now)
                results.append(MacRecoveredRecording(destination: staged.destination, folderName: staged.folder.name,
                                                     outcome: result.outcome, wasCutShort: result.cutShort))
            } catch {
                results.append(MacRecoveredRecording(destination: staged.destination, folderName: staged.folder.name,
                                                     outcome: nil, wasCutShort: false))
            }
        }
        return results
    }
}
