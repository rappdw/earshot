import Foundation

/// Where captured audio goes. MacRecorder conforms.
public protocol MacCaptureSink: AnyObject, Sendable {
    /// 16 kHz mono Int16 for one channel. Called from the capture's serial queue.
    func append(_ samples: [Int16], channel: MeetingChannel)
    /// The capture saw `source` disappear (HAL "is alive" or device list).
    func inputLost(_ source: CaptureSource)
}

public struct MacCaptureDevices: Sendable, Equatable {
    /// The resolved microphone's name.
    public var microphone: String
    /// The Automatic line for the recording screen, nil otherwise.
    public var microphoneNotice: CallMicrophoneNotice?

    public init(microphone: String, microphoneNotice: CallMicrophoneNotice? = nil) {
        self.microphone = microphone
        self.microphoneNotice = microphoneNotice
    }
}

/// The app's capture. Tests use FakeMacCaptureInput; the app MacAudioInput.
public protocol MacCaptureInput: AnyObject, Sendable {
    /// Blocking: resolves `microphone` against the devices now connected, builds the
    /// tap for a call, and starts delivering every track of `mode` to `sink`. May wait
    /// about 60 s on a system permission prompt. Throws MacRecordingStartError.
    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices
    /// Stops the devices and delivers what is still buffered (resampler tail).
    /// When it returns, no more `append` calls come. Idempotent.
    func stopCapture()
}

public struct MacRecordingRequest: Sendable, Equatable {
    public var mode: CaptureMode
    public var title: String
    public var destination: RecordingDestination
    public var microphone: MicrophoneChoice

    public init(mode: CaptureMode, title: String, destination: RecordingDestination,
                microphone: MicrophoneChoice) {
        self.mode = mode
        self.title = title
        self.destination = destination
        self.microphone = microphone
    }
}

/// The points inside `start` where a test can run something else.
public enum MacRecorderStartStep: Sendable, CaseIterable {
    case hiddenFolderCreated, markerWritten, renamed
}

public enum MacRecorderPhase: String, Sendable, CaseIterable { case idle, starting, recording }

public struct MacRecordingStatus: Sendable, Equatable {
    public let phase: MacRecorderPhase
    /// The longest channel's frames.
    public let frames: Int64
    public let folderName: String?
    public let mode: CaptureMode?
    /// The notice of the running recording's microphone; nil when idle.
    public let microphoneNotice: CallMicrophoneNotice?
    /// A warning about the running recording; it never stops the recording.
    public let silenceWarning: MacRecordingWarning?

    public init(phase: MacRecorderPhase, frames: Int64, folderName: String?, mode: CaptureMode?,
                microphoneNotice: CallMicrophoneNotice? = nil, silenceWarning: MacRecordingWarning? = nil) {
        self.phase = phase
        self.frames = frames
        self.folderName = folderName
        self.mode = mode
        self.microphoneNotice = microphoneNotice
        self.silenceWarning = silenceWarning
    }

    public var elapsedSeconds: Double { Double(frames) / Double(CaptureLayout.sampleRate) }
}

public enum MacRecordingStopResult: Sendable, Equatable {
    case saved(folder: MeetingFolder, frames: Int64, reason: RecordingStopReason, notice: MacRecordingNotice?)
    /// No channel had audio: the folder was removed.
    case discarded
    case notRecording
}

/// Records into the app container's staging folder. Control methods (start,
/// stop) are called one at a time by the app model; start and stop block and
/// run off the main actor. append, inputLost, checkInputs and status may be
/// called from any thread. Input methods and onStopRequest are called outside
/// the lock.
public final class MacRecorder: MacCaptureSink, @unchecked Sendable {
    public static let profile = "mac"
    public static let systemAudioDeviceName = "System audio"
    public static let stallSeconds: TimeInterval = 5
    /// A staged folder is made under this hidden name, marked, and only then renamed.
    public static let newFolderPrefix = ".new-"
    /// Call mode: seconds of near audio before a silent microphone is warned about.
    public static let silenceWarningSeconds = 30
    /// earmark's silence-skip level (contract section 14).
    public static let silenceWarningPeakDBFS = -70.0

    /// True when a near-channel peak of `magnitude` (0...32768) is silent by
    /// earmark's rule: the level in dBFS, rounded to one decimal, is at or
    /// below -70.0. True for 0...10, false from 11.
    public static func isSilentPeak(magnitude: Int) -> Bool {
        guard magnitude > 0 else { return true }
        let db = AudioLevel.dB(amplitude: Double(magnitude) / 32768)
        return (db * 10).rounded() / 10 <= silenceWarningPeakDBFS
    }

    private struct State {
        var phase: MacRecorderPhase = .idle
        var mode: CaptureMode?
        var tracks: [CaptureTrack] = []
        var writers: [MeetingChannel: WAVRecordingWriter] = [:]
        var writerFailed = false
        var folder: MeetingFolder?
        var record: MeetingRecord?
        var frames: [MeetingChannel: Int64] = [:]
        var lastAudio: [MeetingChannel: Date] = [:]
        var captureStartedAt: Date?
        var pendingReason: RecordingStopReason?
        var pendingNotice: MacRecordingNotice?
        var stopRequested = false
        var microphoneNotice: CallMicrophoneNotice?
        var microphoneName: String?
        /// The running maximum of the near samples' magnitudes.
        var nearPeakMagnitude = 0
    }

    private let staging: MacRecordingStaging
    private let input: any MacCaptureInput
    private let clock: any Clock
    private let timeZone: TimeZone
    private let logger: AppLogger
    private let maxDataBytes: Int64
    private let onStopRequest: @Sendable (RecordingStopReason, MacRecordingNotice) -> Void
    private let onStartStep: (@Sendable (MacRecorderStartStep) -> Void)?

    private let lock = NSLock()
    private var state = State()

    public init(staging: MacRecordingStaging, input: any MacCaptureInput, clock: any Clock,
                timeZone: TimeZone, logger: AppLogger,
                maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                onStopRequest: @escaping @Sendable (RecordingStopReason, MacRecordingNotice) -> Void,
                onStartStep: (@Sendable (MacRecorderStartStep) -> Void)? = nil) {
        self.staging = staging
        self.input = input
        self.clock = clock
        self.timeZone = timeZone
        self.logger = logger
        self.maxDataBytes = maxDataBytes
        self.onStopRequest = onStopRequest
        self.onStartStep = onStartStep
    }

    private func locked<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    private static func notice(for source: CaptureSource) -> MacRecordingNotice {
        switch source {
        case .microphone: return .microphoneStopped
        case .systemAudio: return .systemAudioStopped
        }
    }

    /// Records the first reason and notice and returns them only the first
    /// time a stop is requested in a recording.
    private static func requestStop(_ s: inout State, _ reason: RecordingStopReason,
                                    _ notice: MacRecordingNotice) -> (RecordingStopReason, MacRecordingNotice)? {
        if s.pendingReason == nil {
            s.pendingReason = reason
            s.pendingNotice = notice
        }
        guard !s.stopRequested else { return nil }
        s.stopRequested = true
        return (reason, notice)
    }

    private func relay(_ request: (RecordingStopReason, MacRecordingNotice)?) {
        guard let request else { return }
        logger.error("stop requested: \(request.0), \(request.1)")
        onStopRequest(request.0, request.1)
    }

    // MARK: Start

    private func abandonStart(folder: MeetingFolder?) {
        let writers = locked { s -> [WAVRecordingWriter] in
            let w = Array(s.writers.values)
            s = State()
            return w
        }
        for writer in writers { try? writer.close() }
        if let folder { try? FileManager.default.removeItem(at: folder.url) }
    }

    /// A new staged folder appears only once its marker exists: it is made under
    /// a hidden name, marked, and then renamed to its real name, so a delivery
    /// pass running at the same time never sees an unmarked folder.
    private func createStagedFolder(in parent: URL, startedAt: Date, title: String) throws -> MeetingFolder {
        let fm = FileManager.default
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let hidden = parent.appendingPathComponent(Self.newFolderPrefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: hidden, withIntermediateDirectories: false)
        onStartStep?(.hiddenFolderCreated)
        do {
            try AtomicFile.write(Data(), to: hidden.appendingPathComponent(RecordingFinisher.markerFileName))
            onStartStep?(.markerWritten)
            let base = MeetingFolderName(startedAt: startedAt, title: title, timeZone: timeZone)
            for n in 1...99 {
                let candidate = n == 1 ? base : base.withCollisionSuffix(n)
                let target = parent.appendingPathComponent(candidate.description, isDirectory: true)
                if fm.fileExists(atPath: target.path) { continue }
                do {
                    try fm.moveItem(at: hidden, to: target)
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    continue
                }
                onStartStep?(.renamed)
                return MeetingFolder(url: target)
            }
            throw MeetingFolderError.nameTaken(base.description)
        } catch {
            try? fm.removeItem(at: hidden)
            throw error
        }
    }

    public func start(_ request: MacRecordingRequest) throws(MacRecordingStartError) -> MeetingFolder {
        let accepted = locked { s -> Bool in
            guard s.phase == .idle else { return false }
            s = State()
            s.phase = .starting
            return true
        }
        guard accepted else { throw .alreadyRecording }

        let now = clock.now()
        let folder: MeetingFolder
        do {
            folder = try createStagedFolder(in: staging.parent(for: request.destination), startedAt: now,
                                            title: request.title)
        } catch {
            logger.error("start failed: folder")
            abandonStart(folder: nil)
            throw .couldNotCreateFolder
        }

        let tracks = CaptureLayout.tracks(for: request.mode)
        var writers: [MeetingChannel: WAVRecordingWriter] = [:]
        do {
            for track in tracks {
                writers[track.channel] = try WAVRecordingWriter(creating: folder.fileURL(track.recordingFileName),
                                                                maxDataBytes: maxDataBytes)
            }
        } catch {
            logger.error("start failed: files")
            for writer in writers.values { try? writer.close() }
            try? FileManager.default.removeItem(at: folder.url)
            abandonStart(folder: nil)
            throw .couldNotCreateFolder
        }

        locked { s in
            s.phase = .recording
            s.mode = request.mode
            s.tracks = tracks
            s.writers = writers
            s.folder = folder
        }
        logger.info("phase \(MacRecorderPhase.recording) mode \(request.mode)")

        let devices: MacCaptureDevices
        do {
            devices = try input.startCapture(mode: request.mode, microphone: request.microphone, sink: self)
        } catch let error as MacRecordingStartError {
            logger.error("start failed: capture")
            abandonStart(folder: folder)
            throw error
        } catch {
            logger.error("start failed: capture")
            abandonStart(folder: folder)
            throw .couldNotStartCapture(status: 0)
        }

        let isCall = request.mode == .call
        let record = MeetingRecord.newRecording(
            title: request.title, mode: request.mode.meetingMode, profile: Self.profile,
            farDevice: isCall ? Self.systemAudioDeviceName : devices.microphone,
            nearDevice: isCall ? devices.microphone : nil,
            sampleRate: WAVRecording.sampleRate, farChannels: 1, nearChannels: isCall ? 1 : nil,
            startedAt: now, endedAt: nil, durationSeconds: nil, stopReason: nil,
            files: MeetingRecord.Files(
                farRemote: CaptureTrack(channel: .far, source: .microphone).recordingFileName,
                nearMe: isCall ? CaptureTrack(channel: .near, source: .microphone).recordingFileName : nil),
            timeZone: timeZone)
        do {
            try folder.writeRecord(record)
        } catch {
            logger.error("start failed: record")
            input.stopCapture()
            abandonStart(folder: folder)
            throw .couldNotCreateFolder
        }
        let startedAt = clock.now()
        locked { s in
            s.record = record
            s.captureStartedAt = startedAt
            s.microphoneNotice = devices.microphoneNotice
            s.microphoneName = devices.microphone
        }
        return folder
    }

    // MARK: Audio

    public func append(_ samples: [Int16], channel: MeetingChannel) {
        let request: (RecordingStopReason, MacRecordingNotice)? = locked { s in
            guard s.phase == .recording, let writer = s.writers[channel], !s.writerFailed,
                  !samples.isEmpty else { return nil }
            do {
                try writer.append(samples)
            } catch {
                s.writerFailed = true
                return Self.requestStop(&s, .recorderExited, .fileFailed)
            }
            s.frames[channel] = writer.frameCount
            if channel == .near { Self.trackNearPeak(&s, samples) }
            s.lastAudio[channel] = clock.now()
            return nil
        }
        relay(request)
    }

    public func inputLost(_ source: CaptureSource) {
        let request: (RecordingStopReason, MacRecordingNotice)? = locked { s in
            guard s.phase == .recording else { return nil }
            return Self.requestStop(&s, .recorderExited, Self.notice(for: source))
        }
        relay(request)
    }

    /// The stall watchdog; the app calls it about once a second while recording.
    public func checkInputs() {
        let request: (RecordingStopReason, MacRecordingNotice)? = locked { s in
            guard s.phase == .recording, let baseline = s.captureStartedAt else { return nil }
            let now = clock.now()
            for track in s.tracks {
                let last = s.lastAudio[track.channel] ?? baseline
                if now.timeIntervalSince(last) >= Self.stallSeconds {
                    return Self.requestStop(&s, .recorderExited, Self.notice(for: track.source))
                }
            }
            return nil
        }
        relay(request)
    }

    /// Updates the running near peak. Stops scanning once it is above the
    /// silent level, since nothing can make it silent again.
    private static func trackNearPeak(_ s: inout State, _ samples: [Int16]) {
        guard isSilentPeak(magnitude: s.nearPeakMagnitude) else { return }
        for sample in samples {
            s.nearPeakMagnitude = max(s.nearPeakMagnitude, Int(Int(sample).magnitude))
            if !isSilentPeak(magnitude: s.nearPeakMagnitude) { break }
        }
    }

    public func status() -> MacRecordingStatus {
        locked { s in
            let silent = s.phase == .recording && s.mode == .call
                && (s.frames[.near] ?? 0) >= Int64(Self.silenceWarningSeconds * CaptureLayout.sampleRate)
                && Self.isSilentPeak(magnitude: s.nearPeakMagnitude)
            return MacRecordingStatus(
                phase: s.phase, frames: s.frames.values.max() ?? 0, folderName: s.folder?.name, mode: s.mode,
                microphoneNotice: s.microphoneNotice,
                silenceWarning: silent ? .silentMicrophone(deviceName: s.microphoneName ?? "the microphone") : nil)
        }
    }

    // MARK: Stop

    public func stop(reason: RecordingStopReason = .manual,
                     notice: MacRecordingNotice? = nil) -> MacRecordingStopResult {
        let active = locked { $0.phase == .recording }
        guard active else { return .notRecording }
        input.stopCapture()

        let taken = locked { s -> State in
            let t = s
            s = State()
            return t
        }
        var maxFrames: Int64 = 0
        for writer in taken.writers.values {
            do {
                try writer.close()
            } catch {
                logger.error("close failed; the finisher repairs the file")
            }
            maxFrames = max(maxFrames, writer.frameCount)
        }
        logger.info("phase \(MacRecorderPhase.idle) frames \(maxFrames)")
        guard let folder = taken.folder else { return .notRecording }
        if maxFrames == 0 {
            try? FileManager.default.removeItem(at: folder.url)
            return .discarded
        }
        let finalReason = taken.pendingReason ?? reason
        let finalNotice = taken.pendingNotice ?? notice
        if var record = taken.record {
            record.setEnded(at: clock.now(), durationSeconds: Int(maxFrames / Int64(CaptureLayout.sampleRate)),
                            stopReason: finalReason.rawValue, timeZone: timeZone)
            do {
                try folder.writeRecord(record)
            } catch {
                logger.error("record write failed; the finisher ends the record")
            }
        }
        return .saved(folder: folder, frames: maxFrames, reason: finalReason, notice: finalNotice)
    }
}
