import Foundation

/// Where captured audio goes. MacRecorder conforms.
public protocol MacCaptureSink: AnyObject, Sendable {
    /// 16 kHz mono Int16 for one channel. Called from the capture's serial queue.
    func append(_ samples: [Int16], channel: MeetingChannel)
    /// The capture saw `source` disappear (HAL "is alive" or device list).
    func inputLost(_ source: CaptureSource)
    /// The near channel's source changed (a switch of microphone): what follows
    /// comes from another device. gapFrames > 0: write that many zeros first;
    /// < 0: drop that many of the near samples that follow. Called on the
    /// capture's serial queue, between appends.
    func nearSourceChanged(gapFrames: Int)
}

public struct MacCaptureDevices: Sendable, Equatable {
    /// The resolved microphone's name.
    public var microphone: String
    /// The Automatic line for the recording screen, nil otherwise.
    public var microphoneNotice: CallMicrophoneNotice?
    /// The resolved microphone's uid; "" when unknown.
    public var microphoneUID: String

    public init(microphone: String, microphoneNotice: CallMicrophoneNotice? = nil,
                microphoneUID: String = "") {
        self.microphone = microphone
        self.microphoneNotice = microphoneNotice
        self.microphoneUID = microphoneUID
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
    /// Reads the HAL now. Blocking, a few ms. Never logs.
    func audioActivity() -> AudioActivitySnapshot
    /// Blocking, up to about 2 s plus a device start. Moves the running call's
    /// near channel to `device` (matched by uid against the devices now
    /// connected). Returns true only after the cut-over, and only then has it
    /// called sink.nearSourceChanged. False leaves the old device recording.
    /// False when not recording, in person, or the device is the current one.
    func switchMicrophone(to device: AudioDeviceInfo) -> Bool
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
    /// Explicit choice, near silent: the name of the microphone "Switch to" moves to.
    public let microphoneOffer: String?
    /// The open end-of-call question's id; nil when none (and always when idle or in person).
    public let callEndQuestion: String?

    public init(phase: MacRecorderPhase, frames: Int64, folderName: String?, mode: CaptureMode?,
                microphoneNotice: CallMicrophoneNotice? = nil, silenceWarning: MacRecordingWarning? = nil,
                microphoneOffer: String? = nil, callEndQuestion: String? = nil) {
        self.phase = phase
        self.frames = frames
        self.folderName = folderName
        self.mode = mode
        self.microphoneNotice = microphoneNotice
        self.silenceWarning = silenceWarning
        self.microphoneOffer = microphoneOffer
        self.callEndQuestion = callEndQuestion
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
        /// The rule for looking again and switching (Call recordings only).
        var follower: CallMicrophoneFollower?
        /// The end-of-call rule (Call recordings only, step 24t).
        var callEnd: CallEndWatch?
        /// Silence is measured from this near frame (the last switch).
        var nearSilenceFromFrame: Int64 = 0
        /// Frames of the next near audio to drop (an overlap at a switch).
        var nearDropPending = 0
        var silenceNotified = false
        var lookLogged = false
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
            if request.mode == .call {
                s.follower = CallMicrophoneFollower(
                    choice: request.microphone, startNotice: devices.microphoneNotice,
                    currentUID: devices.microphoneUID, currentName: devices.microphone)
                s.callEnd = CallEndWatch(recordingID: UUID().uuidString)
            }
        }
        return folder
    }

    // MARK: Audio

    public func append(_ samples: [Int16], channel: MeetingChannel) {
        let request: (RecordingStopReason, MacRecordingNotice)? = locked { s in
            guard s.phase == .recording, let writer = s.writers[channel], !s.writerFailed,
                  !samples.isEmpty else { return nil }
            var samples = samples
            if channel == .near, s.nearDropPending > 0 {
                let drop = min(s.nearDropPending, samples.count)
                samples.removeFirst(drop)
                s.nearDropPending -= drop
                if samples.isEmpty {
                    s.lastAudio[channel] = clock.now()
                    return nil
                }
            }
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

    /// The silence warning's condition, measured since the last switch.
    private static func nearSilent(_ s: State) -> Bool {
        s.phase == .recording && s.mode == .call
            && (s.frames[.near] ?? 0) - s.nearSilenceFromFrame
                >= Int64(silenceWarningSeconds * CaptureLayout.sampleRate)
            && isSilentPeak(magnitude: s.nearPeakMagnitude)
    }

    private static func warning(_ s: State) -> MacRecordingWarning? {
        guard nearSilent(s) else { return nil }
        let name = s.microphoneName ?? "the microphone"
        if let other = s.follower?.offer {
            return .silentMicrophoneOtherInUse(deviceName: name, otherName: other.name)
        }
        return .silentMicrophone(deviceName: name)
    }

    public func status() -> MacRecordingStatus {
        locked { s in
            MacRecordingStatus(
                phase: s.phase, frames: s.frames.values.max() ?? 0, folderName: s.folder?.name, mode: s.mode,
                microphoneNotice: s.microphoneNotice, silenceWarning: Self.warning(s),
                microphoneOffer: Self.nearSilent(s) ? s.follower?.offer?.name : nil,
                callEndQuestion: s.phase == .recording ? s.callEnd?.openQuestionID : nil)
        }
    }

    // MARK: Following the call's microphone (step 24w)

    /// Seconds between follow calls the app makes while recording.
    public static let followIntervalSeconds = 2

    /// Looks at other apps' microphones when a rule can act, and switches when
    /// one says so. Blocking; call off the main actor. Does nothing when not
    /// recording, in person, after a switch, or while a switch is pending.
    public func followCallMicrophone() {
        look(watchingCallEnd: false)
    }

    /// The model's 2 s look (steps 24w and 24t): one HAL read serves both.
    /// Reads when 24w's follower would look, or in any Call recording. Blocking;
    /// call off the main actor. Does nothing when not recording or in person.
    public func watchCall() {
        look(watchingCallEnd: true)
    }

    private func look(watchingCallEnd: Bool) {
        let plan = locked { s -> (follow: Bool, end: Bool, recordingID: String?) in
            guard s.phase == .recording, let follower = s.follower else { return (false, false, nil) }
            let follow = follower.needsLook(nearSilent: Self.nearSilent(s))
            let end = watchingCallEnd && s.callEnd != nil
            return (follow, end, s.callEnd?.recordingID)
        }
        guard plan.follow || plan.end else { return }
        let snapshot = input.audioActivity()
        let now = clock.now()
        let decision = locked { s -> (action: MicrophoneFollowAction, logCount: Bool,
                                      event: CallEndEvent, seen: Int) in
            guard s.phase == .recording, var follower = s.follower else { return (.none, false, .none, 0) }
            let logCount = !s.lookLogged
            s.lookLogged = true
            var action = MicrophoneFollowAction.none
            if plan.follow {
                action = follower.observe(snapshot, nearSilent: Self.nearSilent(s))
                s.follower = follower
            }
            var event = CallEndEvent.none
            var seen = 0
            if plan.end, var watch = s.callEnd, watch.recordingID == plan.recordingID {
                event = watch.observe(snapshot, at: now)
                seen = watch.seenCount
                s.callEnd = watch
            }
            return (action, logCount, event, seen)
        }
        if decision.logCount {
            logger.info("call audio look, other process objects \(snapshot.otherProcessCount)")
        }
        switch decision.event {
        case .none: break
        case .asked: logger.info("call end asked, call apps seen \(decision.seen)")
        case .withdrawn: logger.info("call end question withdrawn")
        case .rearmed: logger.info("call end watch rearmed")
        }
        if case .switchTo(let target, let rule) = decision.action {
            performSwitch(target, rule: rule)
        }
    }

    /// The user's answer. .stopRecording leaves the recording running: the caller
    /// stops it as the Stop button does. .ignored when not recording or the id is
    /// not the open question of this recording.
    public func answerCallEnd(_ answer: CallEndAnswer, questionID: String) -> CallEndAnswerOutcome {
        let outcome = locked { s -> CallEndAnswerOutcome in
            guard s.phase == .recording, var watch = s.callEnd else { return .ignored }
            let result = watch.answer(answer, questionID: questionID)
            s.callEnd = watch
            return result
        }
        if outcome == .ignored {
            logger.info("call end answer ignored")
        } else {
            logger.info("call end answer \(answer)")
        }
        return outcome
    }

    /// Explicit choice: switches to the offered microphone. Blocking. True when
    /// the recording now uses it.
    @discardableResult
    public func useOfferedMicrophone() -> Bool {
        let action = locked { s -> MicrophoneFollowAction in
            guard s.phase == .recording, var follower = s.follower else { return .none }
            let action = follower.acceptOffer()
            s.follower = follower
            return action
        }
        guard case .switchTo(let target, let rule) = action else { return false }
        performSwitch(target, rule: rule)
        return locked { s in
            guard let follower = s.follower else { return false }
            return follower.hasSwitched && follower.currentUID == target.uid
        }
    }

    private func performSwitch(_ target: AudioDeviceInfo, rule: MicrophoneFollowRule) {
        let ok = input.switchMicrophone(to: target)
        // Success is recorded in nearSourceChanged, at the cut-over. A switch
        // still pending here means the cut-over never came.
        locked { s in
            guard var follower = s.follower, follower.pending?.uid == target.uid else { return }
            follower.switchFinished(succeeded: false)
            s.microphoneNotice = .couldNotSwitch(deviceName: target.name, keptName: follower.currentName)
            s.follower = follower
        }
        if ok {
            logger.info("call microphone switched, rule \(rule)")
        } else {
            logger.error("call microphone switch failed, rule \(rule)")
        }
    }

    /// The silence warning to post as a notification, once per recording, after
    /// earshot has looked at other apps and no switch is pending.
    public func takeSilenceNotification() -> MacRecordingWarning? {
        locked { s in
            guard !s.silenceNotified, let follower = s.follower, follower.lookedWhileSilent,
                  follower.pending == nil, let warning = Self.warning(s) else { return nil }
            s.silenceNotified = true
            return warning
        }
    }

    public func nearSourceChanged(gapFrames: Int) {
        let request: (RecordingStopReason, MacRecordingNotice)? = locked { s in
            guard s.phase == .recording, let writer = s.writers[.near], !s.writerFailed else { return nil }
            if gapFrames > 0 {
                var left = gapFrames
                do {
                    while left > 0 {
                        let count = min(left, 16_000)
                        try writer.append([Int16](repeating: 0, count: count))
                        left -= count
                    }
                } catch {
                    s.writerFailed = true
                    return Self.requestStop(&s, .recorderExited, .fileFailed)
                }
                s.frames[.near] = writer.frameCount
                s.lastAudio[.near] = clock.now()
            } else if gapFrames < 0 {
                s.nearDropPending += -gapFrames
            }
            s.nearSilenceFromFrame = writer.frameCount
            s.nearPeakMagnitude = 0
            guard var follower = s.follower, let target = follower.pending else { return nil }
            let previous = follower.currentName
            follower.switchFinished(succeeded: true)
            s.follower = follower
            s.microphoneName = target.name
            s.microphoneNotice = .moved(deviceName: target.name)
            if var record = s.record, let folder = s.folder {
                record.setNearSwitch(to: target.name, from: previous,
                                     atSeconds: Int(writer.frameCount / Int64(CaptureLayout.sampleRate)))
                s.record = record
                do {
                    try folder.writeRecord(record)
                } catch {
                    logger.error("record write failed after switch")
                }
            }
            return nil
        }
        relay(request)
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
