import Foundation

/// The audio source. The app's implementation delivers 16 kHz mono Int16 to
/// MeetingRecorder.append from its own serial queue.
public protocol RecordingInput: AnyObject, Sendable {
    /// For meeting.json far_device; read after startCapture succeeds.
    var deviceName: String { get }
    /// Configures and activates audio and starts delivering. Throws when it cannot.
    func startCapture() throws
    /// Stops delivering. Idempotent. Keeps the audio session.
    func stopCapture()
    /// Once per recording, after its last stopCapture: releases the audio session.
    func endCapture()
}

public struct RecordingStatus: Sendable, Equatable {
    public let phase: RecordingPhase
    public let frames: Int64
    public let folderName: String?
    public let notice: RecordingNotice?

    public init(phase: RecordingPhase, frames: Int64, folderName: String?, notice: RecordingNotice?) {
        self.phase = phase
        self.frames = frames
        self.folderName = folderName
        self.notice = notice
    }

    public var elapsedSeconds: Double { Double(frames) / 16_000 }
}

public enum RecordingStopResult: Sendable, Equatable {
    case saved(folder: MeetingFolder, frames: Int64, reason: RecordingStopReason)
    /// Zero frames: the folder was removed.
    case discarded
    case notRecording
}

/// Control methods (start ... mediaServicesReset) must be called from one
/// thread (the app's main actor). append, status and takeLevel may be called
/// from any thread. Input methods and onStopRequest are called outside the lock.
public final class MeetingRecorder: @unchecked Sendable {
    public static let profile = "iphone"
    public static let wavFileName = "far_remote.wav"

    private struct State {
        var phase: RecordingPhase = .idle
        var writer: WAVRecordingWriter?
        var writerFailed = false
        var folder: MeetingFolder?
        var record: MeetingRecord?
        var title = ""
        var titleChanged = false
        var notice: RecordingNotice?
        var lowStorage = false
        var framesSinceCheck: Int64 = 0
        var pendingReason: RecordingStopReason?
        var stopRequested = false
        var level = LevelAccumulator()
        var frames: Int64 = 0
    }

    private let root: URL
    private let input: any RecordingInput
    private let clock: any Clock
    private let timeZone: TimeZone
    private let availableBytes: @Sendable () -> Int64?
    private let protectFolder: @Sendable (URL) throws -> Void
    private let logger: AppLogger
    private let maxDataBytes: Int64
    private let onStopRequest: @Sendable (RecordingStopReason) -> Void

    private let lock = NSLock()
    private var state = State()

    public init(root: URL, input: any RecordingInput, clock: any Clock, timeZone: TimeZone,
                availableBytes: @escaping @Sendable () -> Int64?,
                protectFolder: @escaping @Sendable (URL) throws -> Void,
                logger: AppLogger,
                maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                onStopRequest: @escaping @Sendable (RecordingStopReason) -> Void) {
        self.root = root
        self.input = input
        self.clock = clock
        self.timeZone = timeZone
        self.availableBytes = availableBytes
        self.protectFolder = protectFolder
        self.logger = logger
        self.maxDataBytes = maxDataBytes
        self.onStopRequest = onStopRequest
    }

    private func locked<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    private func logPhase(_ phase: RecordingPhase, frames: Int64) {
        logger.info("phase \(phase.name) frames \(frames)")
    }

    private func logPhase(_ phase: RecordingPhase) {
        logPhase(phase, frames: locked { $0.frames })
    }

    // MARK: Start

    /// Throws RecordingStartError. Returns the new folder.
    public func start(title: String, context: MeetingContext? = nil) throws -> MeetingFolder {
        let isIdle = locked { $0.phase == .idle }
        guard isIdle else { throw RecordingStartError.alreadyRecording }
        guard RecordingStorage.canStart(availableBytes: availableBytes()) else {
            logger.info("start refused: not enough space")
            throw RecordingStartError.notEnoughSpace
        }
        let now = clock.now()
        let folder: MeetingFolder
        do {
            folder = try MeetingFolder.create(in: root, startedAt: now, title: title, timeZone: timeZone)
        } catch {
            logger.error("start failed: folder")
            throw RecordingStartError.couldNotCreateFolder
        }
        let writer: WAVRecordingWriter
        do {
            try protectFolder(folder.url)
            try AtomicFile.write(Data(), to: folder.fileURL(RecordingFinisher.markerFileName))
            writer = try WAVRecordingWriter(creating: folder.fileURL(Self.wavFileName), maxDataBytes: maxDataBytes)
        } catch {
            logger.error("start failed: files")
            try? FileManager.default.removeItem(at: folder.url)
            throw RecordingStartError.couldNotCreateFolder
        }
        locked { s in
            s = State()
            s.phase = .recording
            s.writer = writer
            s.folder = folder
            s.title = title
        }
        logPhase(.recording, frames: 0)

        do {
            try input.startCapture()
        } catch {
            let failed = locked { s -> WAVRecordingWriter? in
                let w = s.writer
                s = State()
                return w
            }
            try? failed?.close()
            input.endCapture()
            try? FileManager.default.removeItem(at: folder.url)
            logger.error("start failed: microphone")
            logPhase(.idle, frames: 0)
            throw RecordingStartError.couldNotStartMicrophone
        }

        let record = MeetingRecord.newRecording(
            title: title, mode: .inPerson, profile: Self.profile, farDevice: input.deviceName,
            nearDevice: nil, sampleRate: WAVRecording.sampleRate, farChannels: 1, nearChannels: nil,
            startedAt: now, endedAt: nil, durationSeconds: nil, stopReason: nil,
            files: MeetingRecord.Files(farRemote: Self.wavFileName), timeZone: timeZone,
            context: context)
        do {
            try folder.writeRecord(record)
        } catch {
            input.stopCapture()
            input.endCapture()
            let failed = locked { s -> WAVRecordingWriter? in
                let w = s.writer
                s = State()
                return w
            }
            try? failed?.close()
            try? FileManager.default.removeItem(at: folder.url)
            logger.error("start failed: record")
            logPhase(.idle, frames: 0)
            throw RecordingStartError.couldNotCreateFolder
        }
        locked { $0.record = record }
        return folder
    }

    // MARK: Phases

    /// Starts the input again from a non-recording phase. On failure the phase
    /// becomes `failedPhase` with the couldNotResume notice.
    private func restartCapture(failedPhase: RecordingPhase) {
        locked { s in
            s.phase = .recording
            s.notice = nil
        }
        do {
            try input.startCapture()
            logPhase(.recording)
        } catch {
            locked { s in
                s.phase = failedPhase
                s.notice = .couldNotResume
            }
            logger.error("restart failed")
            logPhase(failedPhase)
        }
    }

    public func pause() {
        let wasRecording: Bool? = locked { s in
            switch s.phase {
            case .recording:
                s.phase = .paused
                s.notice = nil
                return true
            case .interrupted:
                s.phase = .paused
                s.notice = nil
                return false
            case .paused, .idle:
                return nil
            }
        }
        guard let wasRecording else { return }
        if wasRecording { input.stopCapture() }
        logPhase(.paused)
    }

    public func resume() {
        let from = locked { $0.phase }
        switch from {
        case .paused, .interrupted:
            restartCapture(failedPhase: from)
        case .recording, .idle:
            return
        }
    }

    public func setTitle(_ title: String) {
        locked { s in
            guard s.phase != .idle else { return }
            s.title = title
            s.titleChanged = true
        }
    }

    public func interruptionBegan() {
        let began = locked { s -> Bool in
            guard s.phase == .recording else { return false }
            s.phase = .interrupted(autoResume: true)
            s.notice = .waitingForInterruption
            return true
        }
        guard began else { return }
        input.stopCapture()
        logPhase(.interrupted(autoResume: true))
    }

    public func interruptionEnded(shouldResume: Bool) {
        let phase = locked { $0.phase }
        guard phase == .interrupted(autoResume: true) else { return }
        if shouldResume {
            restartCapture(failedPhase: phase)
        } else {
            locked { s in
                s.phase = .interrupted(autoResume: false)
                s.notice = .tapResumeAfterInterruption
            }
            logPhase(.interrupted(autoResume: false))
        }
    }

    public func appBecameActive() {
        let phase = locked { $0.phase }
        guard phase == .interrupted(autoResume: true) else { return }
        restartCapture(failedPhase: phase)
    }

    public func inputConfigurationChanged() {
        let isRecording = locked { $0.phase == .recording }
        guard isRecording else { return }
        input.stopCapture()
        do {
            try input.startCapture()
        } catch {
            locked { s in
                s.phase = .interrupted(autoResume: true)
                s.notice = .couldNotResume
            }
            logger.error("restart after input change failed")
            logPhase(.interrupted(autoResume: true))
        }
    }

    public func mediaServicesReset() {
        let active = locked { s -> Bool in
            switch s.phase {
            case .recording, .interrupted:
                s.phase = .interrupted(autoResume: false)
                s.notice = .tapResumeAfterInterruption
                return true
            case .paused, .idle:
                return false
            }
        }
        guard active else { return }
        input.stopCapture()
        logPhase(.interrupted(autoResume: false))
    }

    // MARK: Audio

    public func append(_ samples: [Int16]) {
        let request: RecordingStopReason? = locked { s in
            guard s.phase == .recording, let writer = s.writer, !s.writerFailed, !samples.isEmpty else {
                return nil
            }
            do {
                try writer.append(samples)
            } catch {
                s.writerFailed = true
                return Self.requestStop(&s, .recorderExited)
            }
            s.frames = writer.frameCount
            s.level.add(pcm16: samples)
            s.framesSinceCheck += Int64(samples.count)
            guard s.framesSinceCheck >= RecordingStorage.checkEveryFrames else { return nil }
            s.framesSinceCheck = 0
            switch RecordingStorage.level(availableBytes: availableBytes()) {
            case .ok:
                s.lowStorage = false
                return nil
            case .low:
                s.lowStorage = true
                return nil
            case .critical:
                s.lowStorage = true
                return Self.requestStop(&s, .lowStorage)
            }
        }
        if let request {
            logger.error("stop requested: \(request)")
            onStopRequest(request)
        }
    }

    /// Records the reason (the first one wins) and returns it only the first
    /// time a stop is requested in a recording.
    private static func requestStop(_ s: inout State, _ reason: RecordingStopReason) -> RecordingStopReason? {
        if s.pendingReason == nil { s.pendingReason = reason }
        guard !s.stopRequested else { return nil }
        s.stopRequested = true
        return s.pendingReason
    }

    public func status() -> RecordingStatus {
        locked { s in
            let notice: RecordingNotice?
            if s.phase == .recording {
                notice = s.lowStorage ? .storageLow : nil
            } else {
                notice = s.notice
            }
            return RecordingStatus(phase: s.phase, frames: s.frames, folderName: s.folder?.name, notice: notice)
        }
    }

    /// Level since the last call; silent when nothing came.
    public func takeLevel() -> AudioLevel {
        locked { $0.level.take() }
    }

    // MARK: Stop

    public func stop() -> RecordingStopResult {
        let active = locked { $0.phase != .idle }
        guard active else { return .notRecording }
        input.stopCapture()
        input.endCapture()

        struct Taken {
            var writer: WAVRecordingWriter?
            var folder: MeetingFolder?
            var record: MeetingRecord?
            var title: String
            var titleChanged: Bool
            var reason: RecordingStopReason
            var frames: Int64
        }
        let taken = locked { s -> Taken in
            let t = Taken(writer: s.writer, folder: s.folder, record: s.record, title: s.title,
                          titleChanged: s.titleChanged, reason: s.pendingReason ?? .manual,
                          frames: s.writer?.frameCount ?? s.frames)
            s = State()
            return t
        }
        do {
            try taken.writer?.close()
        } catch {
            logger.error("close failed; the finisher repairs the file")
        }
        logPhase(.idle, frames: taken.frames)
        guard let folder = taken.folder else { return .notRecording }
        if taken.frames == 0 {
            try? FileManager.default.removeItem(at: folder.url)
            return .discarded
        }
        if var record = taken.record {
            if taken.titleChanged { record.setTitle(taken.title) }
            record.setEnded(at: clock.now(), durationSeconds: Int(taken.frames / 16_000),
                            stopReason: taken.reason.rawValue, timeZone: timeZone)
            do {
                try folder.writeRecord(record)
            } catch {
                logger.error("record write failed; the finisher ends the record")
            }
        }
        return .saved(folder: folder, frames: taken.frames, reason: taken.reason)
    }
}
