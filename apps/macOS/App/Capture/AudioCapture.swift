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
            return "The microphone is not allowed. Allow it for earshot in System Settings, Privacy and Security, Microphone."
        case .noDefaultOutputDevice: return "There is no default output device."
        case .tapCreationFailed(let status): return "macOS refused to create the system audio tap (status \(status))."
        case .aggregateCreationFailed(let status): return "macOS refused to create the capture device (status \(status))."
        case .systemAudioNotAuthorized:
            return "System audio recording is not allowed. Allow it for earshot in System Settings, Privacy and Security, then try again."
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
    var buffers: [LevelAccumulator] = []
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
    private var writers: [MeetingChannel: ChannelFileWriter] = [:]
    private var adjustments: [MeetingChannel: LeadingAdjustment] = [:]
    private var timeline = CaptureTimeline(maxFillFrames: 0)
    private var silence: SilenceRunTracker?
    private var separate = false
    private var trackBuffers = false
    private var rate: Double = 0
    private var referenceNanos: UInt64 = 0
    private var configured = false
    private var startLeadMs: [MeetingChannel: Double] = [:]
    private var writeError: String?

    init(published: OSAllocatedUnfairLock<PublishedLevels>) {
        self.published = published
    }

    func configure(rate: Double, routes: [Route], writers: [MeetingChannel: ChannelFileWriter], separate: Bool,
                   trackSilenceOnFar: Bool, trackBuffers: Bool, referenceNanos: UInt64) {
        self.rate = rate
        self.routes = routes
        self.writers = writers
        self.separate = separate
        self.trackBuffers = trackBuffers
        self.referenceNanos = referenceNanos
        self.timeline = CaptureTimeline(maxFillFrames: Int(5 * rate))
        self.silence = trackSilenceOnFar ? SilenceRunTracker(sampleRate: rate) : nil
        self.configured = true
    }

    func process(_ input: CapturedBuffers) {
        guard configured, !input.samples.isEmpty else { return }
        if trackBuffers {
            published.withLock { p in
                while p.buffers.count < input.samples.count { p.buffers.append(LevelAccumulator()) }
                for (index, buffer) in input.samples.enumerated() { p.buffers[index].add(buffer) }
            }
        }
        let frames = input.samples[0].count / input.channelCounts[0]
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
                    let nanos = AudioConvertHostTimeToNanos(input.hostTime)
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

/// Records the mic and, for calls, system audio to 16 kHz mono FLAC files.
/// See apps/steps/18-mac-capture-spike.md. Nothing here runs at launch.
final class AudioCapture: @unchecked Sendable {
    struct Configuration: Sendable {
        var mode: CaptureMode
        /// Ignored for .inPerson.
        var clocking: CaptureClocking
        /// The picker's selection (a device UID).
        var inputUID: String?
        /// For the refusal message only.
        var inputName: String?
    }

    struct Output: Sendable {
        let folder: URL
        /// Per CaptureLayout.tracks(for:).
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
        let folder: URL
        let queue: DispatchQueue
        var tap: SystemAudioTap?
        var ios: [DeviceIO] = []
        var processors: [SourceProcessor] = []
        var urls: [MeetingChannel: URL] = [:]
        var rates = Rates()
        var micName = ""
        var outputName = ""
        var clockName: String?
        var aggregateBuffers = "n/a"
        var excludedProcessObjects = 0
        var referenceNanos: UInt64 = 0

        init(folder: URL, queue: DispatchQueue) {
            self.folder = folder
            self.queue = queue
        }

        /// Stops IO, closes the files and destroys the aggregate and the tap, in
        /// reverse order of creation. Safe on a partly built session.
        func shutdown(deleteFiles: Bool) -> [SourceProcessor.Snapshot] {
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
        let writers: [MeetingChannel: ChannelFileWriter]
    }

    private let configuration: Configuration
    private let writerQueue = DispatchQueue(label: "earshot.capture.writer", qos: .userInitiated)
    private let published = OSAllocatedUnfairLock(initialState: PublishedLevels())
    private let stateLock = NSLock()
    private var running = false
    private var session: Session?
    private var reference: UInt64?
    private static let logger = Logger(subsystem: "earshot", category: "capture")

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    /// Host-time ns of time 0, nil before start.
    var referenceNanos: UInt64? { stateLock.withLock { reference } }

    // MARK: Start

    /// Blocking: may wait up to about 60 s on a system permission prompt. Never
    /// call on the main thread. `folder` must exist.
    func start(writingTo folder: URL) throws {
        let alreadyRunning = stateLock.withLock { () -> Bool in
            if running { return true }
            running = true
            return false
        }
        if alreadyRunning { throw AudioCaptureError.alreadyRunning }
        do {
            let built = try build(folder: folder)
            stateLock.withLock {
                session = built
                reference = built.referenceNanos
            }
        } catch {
            stateLock.withLock { running = false }
            throw error
        }
    }

    private func build(folder: URL) throws -> Session {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioCaptureError.microphoneNotAuthorized
        }
        // The chosen input is looked up again now, before any tap, aggregate or file exists.
        let devices = CoreAudioHAL.allDevices()
        let input = try InputDeviceChoice.resolve(uid: configuration.inputUID, name: configuration.inputName,
                                                  in: devices)
        let micDevice = AudioObjectID(input.objectID)
        let micUID = input.uid

        let session = Session(folder: folder, queue: writerQueue)
        session.micName = input.name
        session.outputName = CoreAudioHAL.defaultOutputDevice().flatMap { try? CoreAudioHAL.deviceName($0) } ?? "none"
        published.withLock { $0 = PublishedLevels() }

        do {
            let plans = try setUpSources(session: session, micDevice: micDevice, micUID: micUID, devices: devices)
            try startSources(session: session, plans: plans)
        } catch {
            _ = session.shutdown(deleteFiles: true)
            throw error
        }
        Self.logger.info("capture started, mode \(self.configuration.mode.rawValue, privacy: .public)")
        return session
    }

    /// Steps 2 to 7 of the plan: devices, tap, formats and files.
    private func setUpSources(session: Session, micDevice: AudioObjectID, micUID: String,
                              devices: [AudioDeviceInfo]) throws -> [Plan] {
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
            switch configuration.clocking {
            case .combined:
                let tap = try SystemAudioTap(layout: .withMicrophone(uid: micUID), excluding: own)
                session.tap = tap
                session.clockName = CaptureDevices.clockName(
                    mainSubDeviceUID: CoreAudioHAL.mainSubDeviceUID(tap.aggregateID), devices: devices)
                let processor = try makeSource(device: tap.aggregateID)
                guard tap.probePermission() else { throw AudioCaptureError.systemAudioNotAuthorized }
                let micFormats = try Self.validatedFormats(micDevice)
                let aggregateFormats = try Self.validatedFormats(tap.aggregateID)
                let m = micFormats.count
                guard aggregateFormats.count == m + 1 else {
                    throw AudioCaptureError.unexpectedBufferLayout(
                        "mic \(m) stream + tap 1 != \(aggregateFormats.count) buffers")
                }
                let rate = try Self.rate(tap.aggregateID)
                session.rates.near = rate
                session.rates.far = rate
                session.aggregateBuffers = Self.channelSummary(aggregateFormats)
                pending.append((processor, tap.aggregateID,
                                [SourceProcessor.Route(channel: .near, buffers: 0..<m),
                                 SourceProcessor.Route(channel: .far, buffers: m..<(m + 1))]))
            case .separate:
                let tap = try SystemAudioTap(layout: .tapOnly, excluding: own)
                session.tap = tap
                let tapProcessor = try makeSource(device: tap.aggregateID)
                let micProcessor = try makeSource(device: micDevice)
                guard tap.probePermission() else { throw AudioCaptureError.systemAudioNotAuthorized }
                let aggregateFormats = try Self.validatedFormats(tap.aggregateID)
                let micFormats = try Self.validatedFormats(micDevice)
                session.rates.far = try Self.rate(tap.aggregateID)
                session.rates.near = try Self.rate(micDevice)
                session.aggregateBuffers = Self.channelSummary(aggregateFormats)
                pending.append((tapProcessor, tap.aggregateID, [SourceProcessor.Route(channel: .far, buffers: 0..<aggregateFormats.count)]))
                pending.append((micProcessor, micDevice, [SourceProcessor.Route(channel: .near, buffers: 0..<micFormats.count)]))
            }
        }

        // Step 7: one writer per track, at its source's device rate.
        let tracks = CaptureLayout.tracks(for: mode)
        var plans: [Plan] = []
        for item in pending {
            let rate = try Self.rate(item.device)
            var writers: [MeetingChannel: ChannelFileWriter] = [:]
            for route in item.routes {
                guard let track = tracks.first(where: { $0.channel == route.channel }) else { continue }
                let url = session.folder.appendingPathComponent(track.fileName)
                session.urls[route.channel] = url
                do {
                    writers[route.channel] = try ChannelFileWriter(url: url, inputSampleRate: rate)
                } catch let error as ChannelFileError {
                    throw AudioCaptureError.fileCreationFailed(track.fileName, error.status)
                }
            }
            plans.append(Plan(processor: item.processor, rate: rate, routes: item.routes, writers: writers))
        }
        return plans
    }

    /// Step 8: set the reference time, hand each processor its writers, start the devices.
    private func startSources(session: Session, plans: [Plan]) throws {
        let isCall = configuration.mode == .call
        let separate = isCall && configuration.clocking == .separate
        let combined = isCall && configuration.clocking == .combined
        let reference = CoreAudioHAL.hostNanosNow()
        session.referenceNanos = reference
        for plan in plans {
            let processor = plan.processor
            let mine = plan.writers
            let routes = plan.routes
            let rate = plan.rate
            writerQueue.sync {
                processor.configure(rate: rate, routes: routes, writers: mine, separate: separate,
                                    trackSilenceOnFar: isCall, trackBuffers: combined, referenceNanos: reference)
            }
        }
        // Separate clocking starts the tap aggregate first, then the mic (creation order).
        for io in session.ios { try io.start() }
    }

    // MARK: Stop

    /// Blocking: stops IO, flushes and closes the files, destroys the aggregate and tap.
    func stop() throws -> Output {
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
        let devices = CaptureDevices(input: current.micName, output: current.outputName, clock: current.clockName)
        return Output(folder: current.folder, files: current.urls, referenceNanos: current.referenceNanos,
                      devices: devices, diagnostics: diagnostics)
    }

    private func makeDiagnostics(session: Session, snapshots: [SourceProcessor.Snapshot],
                                 overloads: Int) -> [CaptureSpikeReport.Line] {
        func line(_ key: String, _ value: String) -> CaptureSpikeReport.Line { .init(key: key, value: value) }
        func rate(_ value: Double?) -> String { value.map { String(format: "%.0f", $0) } ?? "n/a" }
        let isCall = configuration.mode == .call
        var out: [CaptureSpikeReport.Line] = []
        out.append(line("clocking", isCall ? configuration.clocking.rawValue : "n/a"))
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
        if configuration.mode == .call, configuration.clocking == .separate {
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

    /// Combined clocking only: level per aggregate input buffer index.
    func takeBufferLevels() -> [AudioLevel] {
        published.withLock { p -> [AudioLevel] in
            var result: [AudioLevel] = []
            for index in p.buffers.indices { result.append(p.buffers[index].take()) }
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
