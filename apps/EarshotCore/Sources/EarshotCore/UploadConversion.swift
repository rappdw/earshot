import Foundation

/// What a converter measured: the source's length at its own rate, and the
/// length of what it wrote at 16 kHz.
public struct UploadConversionReport: Sendable, Equatable {
    public let sourceFrames: Int64
    public let sourceSampleRate: Double
    public let outputFrames: Int64

    public init(sourceFrames: Int64, sourceSampleRate: Double, outputFrames: Int64) {
        self.sourceFrames = sourceFrames
        self.sourceSampleRate = sourceSampleRate
        self.outputFrames = outputFrames
    }
}

public enum UploadConversionError: Error, Sendable, Equatable, CaseIterable {
    case unreadableSource, couldNotWrite, lengthMismatch, converterMissing
}

/// Turns one audio file into a 16 kHz mono FLAC for upload. The Mac app's
/// AVFoundation converter is the only real one.
public protocol UploadAudioConverting: Sendable {
    /// Reads `source` (any rate, any channel count, WAV or FLAC), mixes to mono,
    /// writes a new 16 kHz mono FLAC at `destination` (absent). Never writes to
    /// `source`. Throws UploadConversionError.unreadableSource or .couldNotWrite.
    func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport
}

/// The default: converts nothing.
public struct NoUploadConverter: UploadAudioConverting {
    public init() {}

    public func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport {
        throw UploadConversionError.converterMissing
    }
}

public struct PreparedUploadAudio: Sendable, Equatable {
    /// What to upload per channel: the converted file, or the original.
    public let files: [MeetingChannel: URL]
    /// The convert-<UUID> folder; nil when nothing was converted.
    public let folder: URL?

    public init(files: [MeetingChannel: URL], folder: URL?) {
        self.files = files
        self.folder = folder
    }

    /// Removes `folder` when set; never the originals.
    public func remove() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

public enum UploadConversion {
    public static let folderPrefix = "convert-"
    public static let frameTolerance: Int64 = RecordingFinisher.frameTolerance
    public static let uploadSampleRate = 16_000

    /// False only when AudioHeader.format says flac, 16000 Hz, 1 channel.
    public static func needsConversion(_ url: URL) -> Bool {
        guard let format = AudioHeader.format(of: url) else { return true }
        return !(format.container == .flac && format.sampleRate == uploadSampleRate && format.channels == 1)
    }

    /// Converts what needs it into a new convert-<UUID> folder in
    /// `stagingDirectory`; the rest is used as is. On any throw the folder is
    /// removed first.
    public static func prepare(_ sources: [(MeetingChannel, URL)], converter: any UploadAudioConverting,
                               stagingDirectory: URL) throws -> PreparedUploadAudio {
        var files: [MeetingChannel: URL] = [:]
        var folder: URL?
        do {
            for (channel, source) in sources {
                guard needsConversion(source) else {
                    files[channel] = source
                    continue
                }
                if folder == nil {
                    let made = stagingDirectory.appendingPathComponent(
                        folderPrefix + UUID().uuidString, isDirectory: true)
                    do {
                        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
                    } catch {
                        throw UploadConversionError.couldNotWrite
                    }
                    folder = made
                }
                guard let folder else { throw UploadConversionError.couldNotWrite }
                let destination = folder.appendingPathComponent(channel.rawValue + ".flac")
                let report: UploadConversionReport
                do {
                    report = try converter.convertForUpload(from: source, to: destination)
                } catch let known as UploadConversionError {
                    throw known
                } catch {
                    throw UploadConversionError.unreadableSource
                }
                try check(report)
                files[channel] = destination
            }
        } catch {
            if let folder { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
        return PreparedUploadAudio(files: files, folder: folder)
    }

    private static func check(_ report: UploadConversionReport) throws {
        guard report.sourceFrames > 0, report.sourceSampleRate > 0 else {
            throw UploadConversionError.unreadableSource
        }
        let expected = Int64((Double(report.sourceFrames) * Double(uploadSampleRate)
                              / report.sourceSampleRate).rounded())
        if abs(report.outputFrames - expected) > frameTolerance { throw UploadConversionError.lengthMismatch }
    }

    /// Removes every directory named convert-* directly in stagingDirectory.
    public static func sweepLeftovers(in stagingDirectory: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: stagingDirectory.path) else { return }
        for name in names where name.hasPrefix(folderPrefix) {
            let url = stagingDirectory.appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                try? fm.removeItem(at: url)
            }
        }
    }
}

/// A single channel whose original is the request key's file; the upload is
/// the prepared file.
public struct ConvertingTranscriptionJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let audio: URL
    public let channel: MeetingChannel
    public let options: TranscriptionOptions
    public let stagingDirectory: URL
    public let converter: any UploadAudioConverting

    public init(audio: URL, channel: MeetingChannel, options: TranscriptionOptions = TranscriptionOptions(),
                stagingDirectory: URL, converter: any UploadAudioConverting) {
        self.audio = audio
        self.channel = channel
        self.options = options
        self.stagingDirectory = stagingDirectory
        self.converter = converter
    }

    /// The key of the plain job over the original file.
    public func requestKey() throws -> String {
        try TranscriptionJob(audio: audio, options: options, stagingDirectory: stagingDirectory).requestKey()
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        let prepared = try UploadConversion.prepare([(channel, audio)], converter: converter,
                                                    stagingDirectory: stagingDirectory)
        defer { prepared.remove() }
        guard let file = prepared.files[channel] else { throw UploadConversionError.couldNotWrite }
        var sent = options
        if prepared.folder != nil { sent.filename = channel.rawValue + ".flac" }
        return try await client.submitTranscription(audio: file, options: sent,
                                                    stagingDirectory: stagingDirectory).job
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript {
        try await client.transcript(id)
    }

    public func failure(for output: EarmarkTranscript) -> JobFailure? { nil }
}

/// A two-channel call whose originals are the request key's files; the upload
/// is the prepared files.
public struct ConvertingCallJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let near: URL
    public let far: URL
    public let options: CallOptions
    public let stagingDirectory: URL
    public let converter: any UploadAudioConverting

    public init(near: URL, far: URL, options: CallOptions = CallOptions(), stagingDirectory: URL,
                converter: any UploadAudioConverting) {
        self.near = near
        self.far = far
        self.options = options
        self.stagingDirectory = stagingDirectory
        self.converter = converter
    }

    /// The key of the plain job over the original files.
    public func requestKey() throws -> String {
        try CallJob(near: near, far: far, options: options, stagingDirectory: stagingDirectory).requestKey()
    }

    /// An old server is found before anything is converted.
    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        _ = try await client.requireCalls()
        let prepared = try UploadConversion.prepare([(.near, near), (.far, far)], converter: converter,
                                                    stagingDirectory: stagingDirectory)
        defer { prepared.remove() }
        guard let nearFile = prepared.files[.near], let farFile = prepared.files[.far] else {
            throw UploadConversionError.couldNotWrite
        }
        return try await client.submitCall(near: nearFile, far: farFile, options: options,
                                           stagingDirectory: stagingDirectory).job
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript {
        try await client.callTranscript(id)
    }

    public func failure(for output: EarmarkTranscript) -> JobFailure? { nil }
}
