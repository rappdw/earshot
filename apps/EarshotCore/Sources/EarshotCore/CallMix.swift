import Foundation

/// Decodes an audio file to 16 kHz mono Float samples in -1...1, in order.
public protocol CallAudioReading: Sendable {
    /// Throws CallAudioError.unreadable when the file cannot be opened or
    /// decoded, .readerMissing from NoCallAudioReader.
    func open(_ url: URL) throws -> any CallAudioStream
}

/// One pass over one file. Used from one thread, never shared.
public protocol CallAudioStream: AnyObject {
    /// The next samples (any count > 0), or nil at the end. Throws CallAudioError.unreadable.
    func next() throws -> [Float]?
}

public enum CallAudioError: Error, Sendable, Equatable { case unreadable, readerMissing }

/// The environment's default: opens nothing.
public struct NoCallAudioReader: CallAudioReading {
    public init() {}

    public func open(_ url: URL) throws -> any CallAudioStream {
        throw CallAudioError.readerMissing
    }
}

public enum CallMixError: Error, Sendable, Equatable, CaseIterable {
    case unreadableSource, couldNotWrite, readerMissing
}

public struct CallMixReport: Sendable, Equatable {
    public let microphoneSamples: Int64
    public let callAudioSamples: Int64
    /// max(microphoneSamples, callAudioSamples)
    public let mixSamples: Int64
    /// max |a + b| over the sum, before scaling
    public let peak: Float
    /// 1, or 0.98 / peak
    public let scale: Float

    public init(microphoneSamples: Int64, callAudioSamples: Int64, mixSamples: Int64, peak: Float, scale: Float) {
        self.microphoneSamples = microphoneSamples
        self.callAudioSamples = callAudioSamples
        self.mixSamples = mixSamples
        self.peak = peak
        self.scale = scale
    }
}

/// Two streams read side by side. A stream that has ended counts as zeros.
private struct Lockstep {
    private struct Side {
        let stream: any CallAudioStream
        var buffer: [Float] = []
        var head = 0
        var ended = false
        var available: Int { buffer.count - head }
        var total: Int64 = 0

        init(_ stream: any CallAudioStream) { self.stream = stream }

        mutating func fill() throws {
            while available == 0 && !ended {
                if let chunk = try stream.next() {
                    buffer = chunk
                    head = 0
                } else {
                    ended = true
                    buffer = []
                    head = 0
                }
            }
        }

        mutating func take(_ count: Int) -> ArraySlice<Float> {
            let slice = buffer[head..<(head + count)]
            head += count
            total += Int64(count)
            return slice
        }
    }

    static let maxChunk = 65_536

    private var a: Side
    private var b: Side

    init(_ a: any CallAudioStream, _ b: any CallAudioStream) {
        self.a = Side(a)
        self.b = Side(b)
    }

    var microphoneSamples: Int64 { a.total }
    var callAudioSamples: Int64 { b.total }

    /// The next sums a + b, or nil when both have ended.
    mutating func next() throws -> [Float]? {
        try a.fill()
        try b.fill()
        let availableA = a.available, availableB = b.available
        if availableA == 0 && availableB == 0 { return nil }
        let count: Int
        if availableA == 0 {
            count = availableB
        } else if availableB == 0 {
            count = availableA
        } else {
            count = min(availableA, availableB)
        }
        let n = min(count, Self.maxChunk)
        let left = availableA > 0 ? Array(a.take(n)) : []
        let right = availableB > 0 ? Array(b.take(n)) : []
        var sums = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let x: Float = left.isEmpty ? 0 : left[i]
            let y: Float = right.isEmpty ? 0 : right[i]
            sums[i] = x + y
        }
        return sums
    }
}

public enum CallMix {
    public static let fileName = "near.wav"
    public static let peakLimit: Float = 0.98

    /// 1 when peak <= peakLimit (or not finite), else peakLimit / peak.
    public static func scale(forPeak peak: Float) -> Float {
        guard peak.isFinite, peak > peakLimit else { return 1 }
        return peakLimit / peak
    }

    /// Int16 of (value * 32768).rounded() (to nearest, ties away from zero),
    /// clamped to -32768...32767; a non-finite value gives 0.
    public static func pcm16(_ value: Float) -> Int16 {
        guard value.isFinite else { return 0 }
        let scaled = (value * 32768).rounded()
        if scaled >= 32767 { return 32767 }
        if scaled <= -32768 { return -32768 }
        return Int16(scaled)
    }

    private static func open(_ microphone: URL, _ callAudio: URL,
                             reader: any CallAudioReading) throws -> Lockstep {
        let first = try reader.open(microphone)
        let second = try reader.open(callAudio)
        return Lockstep(first, second)
    }

    private static func mixError(_ error: any Error) -> CallMixError {
        if let known = error as? CallMixError { return known }
        if let audio = error as? CallAudioError {
            return audio == .readerMissing ? .readerMissing : .unreadableSource
        }
        if error is WAVRecordingError { return .couldNotWrite }
        return .unreadableSource
    }

    /// Reads both files twice through `reader` and writes the mix to
    /// `destination`, which must not exist. Never writes anything else.
    /// On a throw, a partial `destination` is removed.
    public static func write(microphone: URL, callAudio: URL, reader: any CallAudioReading,
                             to destination: URL) throws -> CallMixReport {
        var created = false
        do {
            // Pass 1: the peak of the sum and the lengths.
            var lockstep = try open(microphone, callAudio, reader: reader)
            var peak: Float = 0
            var mixSamples: Int64 = 0
            while let sums = try lockstep.next() {
                for s in sums where s.isFinite { peak = max(peak, abs(s)) }
                mixSamples += Int64(sums.count)
            }
            let microphoneSamples = lockstep.microphoneSamples
            let callAudioSamples = lockstep.callAudioSamples
            if mixSamples == 0 { throw CallMixError.unreadableSource }
            let k = scale(forPeak: peak)

            // Pass 2: the same sums, scaled, written.
            let writer: WAVRecordingWriter
            do {
                writer = try WAVRecordingWriter(creating: destination, syncEveryFrames: Int64.max)
            } catch {
                throw CallMixError.couldNotWrite
            }
            created = true
            var second = try open(microphone, callAudio, reader: reader)
            var pending: [Int16] = []
            pending.reserveCapacity(Lockstep.maxChunk * 2)
            do {
                while let sums = try second.next() {
                    for s in sums { pending.append(pcm16(k == 1 ? s : s * k)) }
                    if pending.count >= Lockstep.maxChunk {
                        try writer.append(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                }
                try writer.append(pending)
                try writer.close()
            } catch {
                try? writer.close()
                throw error
            }
            return CallMixReport(microphoneSamples: microphoneSamples, callAudioSamples: callAudioSamples,
                                 mixSamples: mixSamples, peak: peak, scale: k)
        } catch {
            if created { try? FileManager.default.removeItem(at: destination) }
            throw mixError(error)
        }
    }
}

/// A call whose `near` upload is the mix. The key is over the meeting's own files.
public struct MixCallJob: JobSpec {
    public typealias Output = EarmarkTranscript
    /// The meeting's microphone file.
    public let near: URL
    /// The meeting's call-audio file.
    public let far: URL
    /// harmonize is always sent as false (see init).
    public let options: CallOptions
    public let stagingDirectory: URL
    public let reader: any CallAudioReading
    /// Non-nil for a meeting the Mac did not record: far is converted when
    /// UploadConversion.needsConversion says so, and the server is checked first.
    public let converter: (any UploadAudioConverting)?

    /// Stores `options` with harmonize = false whatever was passed.
    public init(near: URL, far: URL, options: CallOptions = CallOptions(), stagingDirectory: URL,
                reader: any CallAudioReading, converter: (any UploadAudioConverting)? = nil) {
        self.near = near
        self.far = far
        var stored = options
        stored.harmonize = false
        self.options = stored
        self.stagingDirectory = stagingDirectory
        self.reader = reader
        self.converter = converter
    }

    public func requestKey() throws -> String {
        let language = try WhisperLanguage.normalize(options.language)
        let nearIdentity = try Self.identity(of: near, field: "near")
        let farIdentity = try Self.identity(of: far, field: "far")
        return RequestKey.callMix(near: nearIdentity, far: farIdentity,
                                  prompt: InitialPrompt.trim(options.initialPrompt).text,
                                  language: language)
    }

    private static func identity(of url: URL, field: String) throws -> AudioIdentity {
        let identity: AudioIdentity
        do { identity = try AudioIdentity(of: url) } catch { throw EarmarkRequestError.fileMissing(field: field) }
        if identity.size == 0 { throw EarmarkRequestError.fileEmpty(field: field) }
        return identity
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        var farFile = far
        if let converter {
            // An old server is found before anything is decoded or converted.
            _ = try await client.requireCalls()
            let prepared = try UploadConversion.prepare([(.far, far)], converter: converter,
                                                        stagingDirectory: stagingDirectory)
            defer { prepared.remove() }
            guard let converted = prepared.files[.far] else { throw UploadConversionError.couldNotWrite }
            farFile = converted
            return try await upload(farFile, using: client)
        }
        return try await upload(farFile, using: client)
    }

    /// Writes the mix into its own convert-<UUID> folder, sends it with `farFile`,
    /// and removes the folder whatever happens.
    private func upload(_ farFile: URL, using client: EarmarkClient) async throws -> AcceptedJob {
        let folder = stagingDirectory.appendingPathComponent(
            UploadConversion.folderPrefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw CallMixError.couldNotWrite
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let mix = folder.appendingPathComponent(CallMix.fileName)
        _ = try CallMix.write(microphone: near, callAudio: far, reader: reader, to: mix)
        return try await client.submitCall(near: mix, far: farFile, options: options,
                                           stagingDirectory: stagingDirectory).job
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript {
        try await client.callTranscript(id)
    }

    public func failure(for output: EarmarkTranscript) -> JobFailure? { nil }
}

extension RequestKey {
    /// SHA-256 (first 16 hex digits) of the UTF-8 bytes
    /// "call-mix|<near name>|<near size>|<near mtime>|<far name>|<far size>|<far mtime>|<prompt>|<language>"
    /// with prompt and language "" when nil.
    public static func callMix(near: AudioIdentity, far: AudioIdentity, prompt: String?, language: String?) -> String {
        let text = "call-mix|\(near.fileName)|\(near.size)|\(near.modifiedSeconds)|"
            + "\(far.fileName)|\(far.size)|\(far.modifiedSeconds)|"
            + "\(prompt ?? "")|\(language ?? "")"
        return String(PortableSHA256.hexDigest(Array(text.utf8)).prefix(length))
    }
}
