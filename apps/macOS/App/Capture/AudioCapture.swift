import AVFoundation
import CoreAudio
import EarshotCore
import Foundation
import os

enum AudioCaptureError: Error, Equatable, CustomStringConvertible {
    case alreadyRunning, notRunning
    case microphoneNotAuthorized
    case noDefaultOutputDevice
    case tapCreationFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)
    /// The permission probe failed.
    case systemAudioNotAuthorized
    case ioProcCreationFailed(OSStatus)
    case deviceStartFailed(OSStatus)
    case unsupportedStreamFormat(String)
    case unexpectedBufferLayout(String)
    case fileCreationFailed(String, OSStatus)

    var description: String {
        switch self {
        case .alreadyRunning: return "A recording is already running."
        case .notRunning: return "No recording is running."
        case .microphoneNotAuthorized:
            return "The microphone is not allowed. Allow it for \(AppInfo.displayName) in System Settings, Privacy and Security, Microphone."
        case .noDefaultOutputDevice: return "There is no default output device."
        case .tapCreationFailed(let status): return "macOS refused to create the system audio tap (status \(status))."
        case .aggregateCreationFailed(let status): return "macOS refused to create the capture device (status \(status))."
        case .systemAudioNotAuthorized:
            return "System audio recording is not allowed. Allow it for \(AppInfo.displayName) in System Settings, Privacy and Security, then try again."
        case .ioProcCreationFailed(let status): return "Could not start reading audio (status \(status))."
        case .deviceStartFailed(let status): return "Could not start the audio device (status \(status))."
        case .unsupportedStreamFormat(let detail): return "The audio format is not supported: \(detail)."
        case .unexpectedBufferLayout(let detail): return "The audio streams are not laid out as expected: \(detail)."
        case .fileCreationFailed(let name, let status): return "Could not create \(name) (status \(status))."
        }
    }
}

/// A copy of one IO callback's input, made on the IO thread.
struct CapturedBuffers: Sendable {
    let sampleTime: Double
    let hostTime: UInt64
    let samples: [[Float]]
    let channelCounts: [Int]

    init(input: UnsafePointer<AudioBufferList>, time: AudioTimeStamp) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var copied: [[Float]] = []
        var counts: [Int] = []
        copied.reserveCapacity(list.count)
        counts.reserveCapacity(list.count)
        for buffer in list {
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            if let data = buffer.mData, count > 0 {
                copied.append(Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)))
            } else {
                copied.append([])
            }
            counts.append(max(1, Int(buffer.mNumberChannels)))
        }
        self.sampleTime = time.mSampleTime
        self.hostTime = time.mHostTime
        self.samples = copied
        self.channelCounts = counts
    }
}

struct PublishedLevels: Sendable {
    var channels: [MeetingChannel: LevelAccumulator] = [:]
}

/// Everything that happens to one device's callbacks after they leave the IO
/// thread. Used only on the capture's writer queue.
final class SourceProcessor: @unchecked Sendable {
    struct Route {
        let channel: MeetingChannel
        let buffers: Range<Int>
    }

    struct Snapshot: Sendable {
        var gaps = 0, filledFrames = 0, droppedFrames = 0, discontinuities = 0
        var longestZeroRunSeconds: Double?
        var longZeroRuns: Int?
        var startLeadMs: [MeetingChannel: Double] = [:]
        var writeError: String?
    }

    private let published: OSAllocatedUnfairLock<PublishedLevels>
    private var routes: [Route] = []
    private var writers: [MeetingChannel: any CaptureChannelOutput] = [:]
    private var adjustments: [MeetingChannel: LeadingAdjustment] = [:]
    private var timeline = CaptureTimeline(maxFillFrames: 0)
    private var silence: SilenceRunTracker?
    private var separate = false
    private var rate: Double = 0
    private var referenceNanos: UInt64 = 0
    private var configured = false
    private var startLeadMs: [MeetingChannel: Double] = [:]
    private var writeError: String?
    /// Host-time ns just after the last buffer processed (step 24w).
    private var lastEndNanos: UInt64?
    /// Set by detach(): later buffers are ignored.
    private var detached = false
    /// Standby (a microphone being switched to): called with the first
    /// buffer's host-time ns before that buffer is written.
    private var cutover: ((UInt64) -> Void)?
    private var cutoverDone = false
    private var cancelled = false

    init(published: OSAllocatedUnfairLock<PublishedLevels>) {
        self.published = published
    }

    /// `cutover` set puts the processor in standby: on its first buffer it calls
    /// `cutover(firstSampleNanos)` and then writes that buffer normally.
    func configure(rate: Double, routes: [Route], writers: [MeetingChannel: any CaptureChannelOutput],
                   separate: Bool, trackSilenceOnFar: Bool, referenceNanos: UInt64,
                   cutover: ((UInt64) -> Void)? = nil) {
        self.cutover = cutover
        self.rate = rate
        self.routes = routes
        self.writers = writers
        self.separate = separate
        self.referenceNanos = referenceNanos
        self.timeline = CaptureTimeline(maxFillFrames: Int(5 * rate))
        self.silence = trackSilenceOnFar ? SilenceRunTracker(sampleRate: rate) : nil
        self.configured = true
    }

    func process(_ input: CapturedBuffers) {
        guard configured, !detached, !cancelled, !input.samples.isEmpty else { return }
        let nanos = AudioConvertHostTimeToNanos(input.hostTime)
        if let cutover, !cutoverDone {
            cutoverDone = true
            cutover(nanos)
        }
        let frames = input.samples[0].count / input.channelCounts[0]
        lastEndNanos = NearSwitchGap.endNanos(firstSampleNanos: nanos, frames: frames, sampleRate: rate)
        let placement = timeline.place(sampleTime: input.sampleTime, frameCount: frames)

        for route in routes {
            guard route.buffers.upperBound <= input.samples.count else { continue }
            var monos: [[Float]] = []
            for index in route.buffers {
                monos.append(Downmix.mono(interleaved: input.samples[index], channelCount: input.channelCounts[index]))
            }
            var mono = Downmix.average(monos)
            if placement.dropFromStart > 0 { mono = Array(mono.dropFirst(placement.dropFromStart)) }
            if placement.zerosBefore > 0 { mono = [Float](repeating: 0, count: placement.zerosBefore) + mono }

            if separate {
                if adjustments[route.channel] == nil {
                    let lead = StartAlignment.leadingFrames(firstSampleNanos: nanos, referenceNanos: referenceNanos,
                                                            sampleRate: rate)
                    adjustments[route.channel] = LeadingAdjustment(frames: lead)
                    startLeadMs[route.channel] = Double(lead) / rate * 1000
                }
                if var adjustment = adjustments[route.channel] {
                    mono = adjustment.apply(mono)
                    adjustments[route.channel] = adjustment
                }
            }

            let finalSamples = mono
            let channel = route.channel
            published.withLock { p in
                var acc = p.channels[channel] ?? LevelAccumulator()
                acc.add(finalSamples)
                p.channels[channel] = acc
            }
            if route.channel == .far, silence != nil { silence?.add(mono) }

            if let writer = writers[route.channel] {
                do {
                    try writer.append(mono)
                } catch {
                    if writeError == nil { writeError = "\(route.channel.audioBaseName): \(error)" }
                    try? writer.finish()
                    writers[route.channel] = nil
                }
            }
        }
    }

    /// Finishes the writers (the resampler tail reaches the sink), ignores every
    /// later buffer and returns the host-time ns just after the last buffer
    /// processed, nil if there was none. Runs on the writer queue.
    func detach() -> UInt64? {
        for (channel, writer) in writers {
            do { try writer.finish() } catch {
                if writeError == nil { writeError = "\(channel.audioBaseName): \(error)" }
            }
        }
        writers = [:]
        detached = true
        return lastEndNanos
    }

    /// True if the cut-over already happened. Otherwise marks the standby
    /// cancelled, so later buffers are ignored. Runs on the writer queue.
    func cancelStandby() -> Bool {
        if cutoverDone { return true }
        cancelled = true
        return false
    }

    /// Closes every file and returns the counters.
    func finish() -> Snapshot {
        for (channel, writer) in writers {
            do { try writer.finish() } catch {
                if writeError == nil { writeError = "\(channel.audioBaseName): \(error)" }
            }
        }
        writers = [:]
        var snapshot = Snapshot()
        snapshot.gaps = timeline.gapCount
        snapshot.filledFrames = timeline.filledFrames
        snapshot.droppedFrames = timeline.droppedFrames
        snapshot.discontinuities = timeline.discontinuityCount
        snapshot.longestZeroRunSeconds = silence?.longestRunSeconds
        snapshot.longZeroRuns = silence?.longRunCount
        snapshot.startLeadMs = startLeadMs
        snapshot.writeError = writeError
        return snapshot
    }
}

/// Records the mic and, for calls, system audio, each on its own device and
/// placed on one time 0 ("Separate" clocking), to 16 kHz mono FLAC files (the
/// Capture Spike) or through a sink (the recorder). Nothing here runs at launch.
final class AudioCapture: @unchecked Sendable {
    struct Configuration: Sendable {
        enum Output: Sendable {
            /// The spike: one FLAC per track in `folder`, which must exist.
            case flacFiles(folder: URL)
            /// The recorder: 16 kHz mono Int16 to the sink.
            case sink(any MacCaptureSink)
        }

        var mode: CaptureMode
        var microphone: MicrophoneChoice
        var output: Output
        /// Called once, from a Core Audio queue, when the microphone disappears.
        var onInputLost: (@Sendable (CaptureSource) -> Void)?
    }

    struct Output: Sendable {
        /// The folder of a `.flacFiles` capture; nil for a sink.
        let folder: URL?
        /// Per CaptureLayout.tracks(for:). Empty for a sink.
        let files: [MeetingChannel: URL]
        /// Host-time ns of "time 0" of the files.
        let referenceNanos: UInt64
        let devices: CaptureDevices
        let diagnostics: [CaptureSpikeReport.Line]
    }

    private struct Rates {
        var near: Double?
        var far: Double?
    }

    /// The live pieces of one recording.
    private final class Session {
        let folder: URL?
        let queue: DispatchQueue
        var tap: SystemAudioTap?
        var watch: InputLossWatch?
        var ios: [DeviceIO] = []
        var processors: [SourceProcessor] = []
        var urls: [MeetingChannel: URL] = [:]
        var rates = Rates()
        var micName = ""
        var micNotice: CallMicrophoneNotice?
        var outputName = ""
        var aggregateBuffers = "n/a"
        var excludedProcessObjects = 0
        var referenceNanos: UInt64 = 0
        /// The call's microphone input and its processor, replaced by a switch (step 24w).
        var nearIO: DeviceIO?
        var nearProcessor: SourceProcessor?
        var micUID = ""

        init(folder: URL?, queue: DispatchQueue) {
            self.folder = folder
            self.queue = queue
        }

        /// Stops listening for a lost input, stops IO, finishes every output (the
        /// resampler's tail reaches the sink here) and destroys the aggregate and
        /// the tap, in reverse order of creation. Safe on a partly built session.
        func shutdown(deleteFiles: Bool) -> [SourceProcessor.Snapshot] {
            watch?.invalidate()
            watch = nil
            for io in ios.reversed() { io.stop() }
            self.queue.sync {}
            let snapshots = processors.map { processor in self.queue.sync { processor.finish() } }
            if deleteFiles {
                for url in urls.values { try? FileManager.default.removeItem(at: url) }
            }
            tap?.destroy()
            return snapshots
        }
    }

    private struct Plan {
        let processor: SourceProcessor
        let rate: Double
        let routes: [SourceProcessor.Route]
        let writers: [MeetingChannel: any CaptureChannelOutput]
    }

    private let configuration: Configuration
    private let writerQueue = DispatchQueue(label: "earshot.capture.writer", qos: .userInitiated)
    private let published = OSAllocatedUnfairLock(initialState: PublishedLevels())
    private let stateLock = NSLock()
    /// Held by switchMicrophone and stop, so a stop waits for a switch in progress.
    private let controlLock = NSLock()
    private var running = false
    private var session: Session?
    private var reference: UInt64?
    private static let logger = AppLogger.app("capture")

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    /// Host-time ns of time 0, nil before start.
    var referenceNanos: UInt64? { stateLock.withLock { reference } }

    /// The resolved microphone's name, "" before start.
    var microphoneName: String { stateLock.withLock { session?.micName ?? "" } }

    /// The resolved microphone's uid, "" before start. Changes after a switch.
    var microphoneUID: String { stateLock.withLock { session?.micUID ?? "" } }

    /// The Automatic line for the recording screen, nil before start or when there is none.
    var microphoneNotice: CallMicrophoneNotice? { stateLock.withLock { session?.micNotice } }

    private enum CallMicrophoneOutcome: String, CaseIterable {
        case found, noneFound = "none-found", several
    }

    // MARK: Start

    /// Blocking: may wait up to about 60 s on a system permission prompt. Never
    /// call on the main thread.
    func start() throws {
        let alreadyRunning = stateLock.withLock { () -> Bool in
            if running { return true }
            running = true
            return false
        }
        if alreadyRunning { throw AudioCaptureError.alreadyRunning }
        do {
            let built = try build()
            stateLock.withLock {
                session = built
                reference = built.referenceNanos
            }
        } catch {
            stateLock.withLock { running = false }
            throw error
        }
    }

    private func build() throws -> Session {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioCaptureError.microphoneNotAuthorized
        }
        // The microphone is looked up again now, before any tap, aggregate or file exists.
        let devices = CoreAudioHAL.allDevices()
        let defaultUID = CoreAudioHAL.defaultInputDevice().flatMap { try? CoreAudioHAL.deviceUID($0) }
        let resolution = try configuration.microphone.resolveAtStart(
            mode: configuration.mode, devices: devices, defaultUID: defaultUID,
            ownPID: Int32(getpid()), inputUses: { CoreAudioHAL.processInputUses() })
        let input = resolution.device
        if case .automatic = configuration.microphone, configuration.mode == .call {
            let outcome: CallMicrophoneOutcome
            switch resolution.notice {
            case nil: outcome = .found
            case .noCallMicrophone?: outcome = .noneFound
            case .severalInUse?: outcome = .several
            // Only a switch after Start produces these; they never occur here.
            case .moved?, .couldNotSwitch?: outcome = .found
            }
            Self.logger.info("call microphone \(outcome)")
        }
        let micDevice = AudioObjectID(input.objectID)

        let folder: URL?
        if case .flacFiles(let url) = configuration.output { folder = url } else { folder = nil }
        let session = Session(folder: folder, queue: writerQueue)
        session.micName = input.name
        session.micUID = input.uid
        session.micNotice = resolution.notice
        session.outputName = CoreAudioHAL.defaultOutputDevice().flatMap { try? CoreAudioHAL.deviceName($0) } ?? "none"
        published.withLock { $0 = PublishedLevels() }

        do {
            let plans = try setUpSources(session: session, micDevice: micDevice)
            try startSources(session: session, plans: plans)
            if let lost = configuration.onInputLost {
                // Registered once the devices run; a microphone already gone failed the start.
                session.watch = InputLossWatch(device: micDevice, uid: input.uid) { lost(.microphone) }
            }
        } catch {
            _ = session.shutdown(deleteFiles: true)
            throw error
        }
        Self.logger.info("capture started, mode \(self.configuration.mode)")
        return session
    }

    /// Steps 2 to 7 of the plan: devices, tap, formats and files.
    private func setUpSources(session: Session, micDevice: AudioObjectID) throws -> [Plan] {
        let mode = configuration.mode
        let isCall = mode == .call
        var pending: [(processor: SourceProcessor, device: AudioObjectID, routes: [SourceProcessor.Route])] = []

        func makeSource(device: AudioObjectID) throws -> SourceProcessor {
            let processor = SourceProcessor(published: published)
            let queue = writerQueue
            let io = try DeviceIO(device: device) { input, time in
                let captured = CapturedBuffers(input: input, time: time)
                queue.async { processor.process(captured) }
            }
            session.ios.append(io)
            session.processors.append(processor)
            return processor
        }

        if !isCall {
            let processor = try makeSource(device: micDevice)
            let formats = try Self.validatedFormats(micDevice)
            session.rates.far = try Self.rate(micDevice)
            session.aggregateBuffers = Self.channelSummary(formats)
            pending.append((processor, micDevice, [SourceProcessor.Route(channel: .far, buffers: 0..<formats.count)]))
        } else {
            let own = (try? CoreAudioHAL.ownProcessObjects()) ?? []
            session.excludedProcessObjects = own.count
            let tap = try SystemAudioTap(excluding: own)
            session.tap = tap
            let tapProcessor = try makeSource(device: tap.aggregateID)
            let micProcessor = try makeSource(device: micDevice)
            session.nearIO = session.ios.last
            session.nearProcessor = micProcessor
            guard tap.probePermission() else { throw AudioCaptureError.systemAudioNotAuthorized }
            let aggregateFormats = try Self.validatedFormats(tap.aggregateID)
            let micFormats = try Self.validatedFormats(micDevice)
            session.rates.far = try Self.rate(tap.aggregateID)
            session.rates.near = try Self.rate(micDevice)
            session.aggregateBuffers = Self.channelSummary(aggregateFormats)
            pending.append((tapProcessor, tap.aggregateID, [SourceProcessor.Route(channel: .far, buffers: 0..<aggregateFormats.count)]))
            pending.append((micProcessor, micDevice, [SourceProcessor.Route(channel: .near, buffers: 0..<micFormats.count)]))
        }

        // Step 7: one writer per track, at its source's device rate.
        let tracks = CaptureLayout.tracks(for: mode)
        var plans: [Plan] = []
        for item in pending {
            let rate = try Self.rate(item.device)
            var writers: [MeetingChannel: any CaptureChannelOutput] = [:]
            for route in item.routes {
                guard let track = tracks.first(where: { $0.channel == route.channel }) else { continue }
                switch configuration.output {
                case .flacFiles(let folder):
                    let url = folder.appendingPathComponent(track.fileName)
                    session.urls[route.channel] = url
                    do {
                        writers[route.channel] = try ChannelFileWriter(url: url, inputSampleRate: rate)
                    } catch let error as ChannelFileError {
                        throw AudioCaptureError.fileCreationFailed(track.fileName, error.status)
                    }
                case .sink(let sink):
                    do {
                        writers[route.channel] = try RecorderChannelOutput(channel: route.channel, inputRate: rate,
                                                                           sink: sink)
                    } catch {
                        throw AudioCaptureError.unsupportedStreamFormat("the sample rate cannot be converted")
                    }
                }
            }
            plans.append(Plan(processor: item.processor, rate: rate, routes: item.routes, writers: writers))
        }
        return plans
    }

    /// Step 8: set the reference time, hand each processor its outputs, start the devices.
    private func startSources(session: Session, plans: [Plan]) throws {
        let isCall = configuration.mode == .call
        let reference = CoreAudioHAL.hostNanosNow()
        session.referenceNanos = reference
        for plan in plans {
            let processor = plan.processor
            let mine = plan.writers
            let routes = plan.routes
            let rate = plan.rate
            // Every call is placed on one time 0; an in-person recording has one source.
            writerQueue.sync {
                processor.configure(rate: rate, routes: routes, writers: mine, separate: isCall,
                                    trackSilenceOnFar: isCall, referenceNanos: reference)
            }
        }
        // The tap aggregate starts first, then the mic (creation order).
        for io in session.ios { try io.start() }
    }

    // MARK: Stop

    /// Blocking: stops IO, finishes every output, destroys the aggregate and tap.
    func stop() throws -> Output {
        controlLock.lock()
        defer { controlLock.unlock() }
        let current = stateLock.withLock { () -> Session? in
            let s = session
            session = nil
            return s
        }
        guard let current else { throw AudioCaptureError.notRunning }
        let overloads = current.ios.reduce(0) { $0 + $1.overloadCount }
        let snapshots = current.shutdown(deleteFiles: false)
        stateLock.withLock { running = false }

        let diagnostics = makeDiagnostics(session: current, snapshots: snapshots, overloads: overloads)
        Self.logger.info("capture stopped, overloads \(overloads)")
        let devices = CaptureDevices(input: current.micName, output: current.outputName)
        return Output(folder: current.folder, files: current.urls, referenceNanos: current.referenceNanos,
                      devices: devices, diagnostics: diagnostics)
    }

    private func makeDiagnostics(session: Session, snapshots: [SourceProcessor.Snapshot],
                                 overloads: Int) -> [CaptureSpikeReport.Line] {
        func line(_ key: String, _ value: String) -> CaptureSpikeReport.Line { .init(key: key, value: value) }
        func rate(_ value: Double?) -> String { value.map { String(format: "%.0f", $0) } ?? "n/a" }
        let isCall = configuration.mode == .call
        var out: [CaptureSpikeReport.Line] = []
        out.append(line("device rate near", rate(session.rates.near)))
        out.append(line("device rate far", rate(session.rates.far)))
        out.append(line("aggregate input buffers", session.aggregateBuffers))
        out.append(line("excluded process objects", "\(session.excludedProcessObjects)"))
        out.append(line("overloads", "\(overloads)"))
        out.append(line("gaps filled", "\(snapshots.reduce(0) { $0 + $1.gaps })"))
        out.append(line("frames filled", "\(snapshots.reduce(0) { $0 + $1.filledFrames })"))
        out.append(line("frames dropped", "\(snapshots.reduce(0) { $0 + $1.droppedFrames })"))
        out.append(line("discontinuities", "\(snapshots.reduce(0) { $0 + $1.discontinuities })"))
        if isCall {
            let longest = snapshots.compactMap(\.longestZeroRunSeconds).max() ?? 0
            let runs = snapshots.compactMap(\.longZeroRuns).reduce(0, +)
            out.append(line("far longest exact-zero run s", String(format: "%.1f", longest)))
            out.append(line("far exact-zero runs over 2 s", "\(runs)"))
        }
        if isCall {
            for (key, channel) in [("start lead near ms", MeetingChannel.near), ("start lead far ms", MeetingChannel.far)] {
                let value = snapshots.compactMap { $0.startLeadMs[channel] }.first
                out.append(line(key, value.map { String(format: "%.1f", $0) } ?? "n/a"))
            }
        }
        if let error = snapshots.compactMap(\.writeError).first {
            out.append(line("write error", error))
        }
        return out
    }

    // MARK: Switching the call's microphone (step 24w)

    /// Blocking, up to about 2 s plus a device start; never call on the main
    /// thread. Starts the microphone with `uid` next to the one recording, and
    /// at its first buffer, on the writer queue, closes the old near output,
    /// tells the sink the near source changed (with the gap measured from host
    /// times) and starts writing the new device. The old device is stopped
    /// only after that. Every failure before the cut-over returns false with
    /// the old device still recording.
    func switchMicrophone(toUID uid: String) -> Bool {
        controlLock.lock()
        defer { controlLock.unlock() }
        guard case .sink(let sink) = configuration.output, configuration.mode == .call else { return false }
        let current = stateLock.withLock { session }
        guard let session = current, let oldIO = session.nearIO, let oldProcessor = session.nearProcessor,
              uid != session.micUID else { return false }
        guard let target = InputDeviceChoice.pickable(CoreAudioHAL.allDevices()).first(where: { $0.uid == uid })
        else { return false }
        let device = AudioObjectID(target.objectID)

        let processor = SourceProcessor(published: published)
        let queue = writerQueue
        let cutSignal = DispatchSemaphore(value: 0)
        var newIO: DeviceIO?
        do {
            let formats = try Self.validatedFormats(device)
            let rate = try Self.rate(device)
            let output = try RecorderChannelOutput(channel: .near, inputRate: rate, sink: sink)
            let cut: (UInt64) -> Void = { firstNanos in
                let end = oldProcessor.detach()
                let gap = end.map { NearSwitchGap.frames(previousEndNanos: $0, nextStartNanos: firstNanos) } ?? 0
                sink.nearSourceChanged(gapFrames: gap)
                cutSignal.signal()
            }
            writerQueue.sync {
                processor.configure(rate: rate, routes: [SourceProcessor.Route(channel: .near, buffers: 0..<formats.count)],
                                    writers: [.near: output], separate: false, trackSilenceOnFar: false,
                                    referenceNanos: session.referenceNanos, cutover: cut)
            }
            let io = try DeviceIO(device: device) { input, time in
                let captured = CapturedBuffers(input: input, time: time)
                queue.async { processor.process(captured) }
            }
            newIO = io
            try io.start()
        } catch {
            newIO?.stop()
            writerQueue.sync {}
            Self.logger.error("microphone switch failed to start")
            return false
        }

        if cutSignal.wait(timeout: .now() + 2) == .timedOut {
            let happened = writerQueue.sync { processor.cancelStandby() }
            if !happened {
                newIO?.stop()
                writerQueue.sync {}
                Self.logger.error("microphone switch timed out")
                return false
            }
        }

        // The cut-over happened: the new device is the near source.
        session.watch?.invalidate()
        session.watch = nil
        oldIO.stop()
        if let newIO {
            session.ios.append(newIO)
            session.nearIO = newIO
        }
        session.processors.append(processor)
        session.nearProcessor = processor
        if let lost = configuration.onInputLost {
            session.watch = InputLossWatch(device: device, uid: uid) { lost(.microphone) }
        }
        stateLock.withLock {
            session.micName = target.name
            session.micUID = uid
        }
        Self.logger.info("microphone switched")
        return true
    }

    // MARK: Levels

    /// Level per channel since the last call.
    func takeLevels() -> [MeetingChannel: AudioLevel] {
        published.withLock { p -> [MeetingChannel: AudioLevel] in
            var result: [MeetingChannel: AudioLevel] = [:]
            for channel in Array(p.channels.keys) {
                if var accumulator = p.channels[channel] {
                    result[channel] = accumulator.take()
                    p.channels[channel] = accumulator
                }
            }
            return result
        }
    }

    // MARK: Helpers

    private static func rate(_ device: AudioObjectID) throws -> Double {
        do { return try CoreAudioHAL.nominalSampleRate(device) } catch {
            throw AudioCaptureError.unexpectedBufferLayout("could not read the sample rate")
        }
    }

    /// Every input stream must be linear PCM, float, 32-bit.
    private static func validatedFormats(_ device: AudioObjectID) throws -> [AudioStreamBasicDescription] {
        let formats: [AudioStreamBasicDescription]
        do { formats = try CoreAudioHAL.inputStreamFormats(device) } catch {
            throw AudioCaptureError.unexpectedBufferLayout("could not read the input streams")
        }
        guard !formats.isEmpty else { throw AudioCaptureError.unexpectedBufferLayout("a device has no input streams") }
        for (index, format) in formats.enumerated() {
            let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            guard format.mFormatID == kAudioFormatLinearPCM, isFloat, format.mBitsPerChannel == 32 else {
                throw AudioCaptureError.unsupportedStreamFormat(
                    "buffer \(index): \(format.mBitsPerChannel)-bit, flags \(format.mFormatFlags)")
            }
        }
        return formats
    }

    private static func channelSummary(_ formats: [AudioStreamBasicDescription]) -> String {
        formats.map { String($0.mChannelsPerFrame) }.joined(separator: ", ")
    }
}
