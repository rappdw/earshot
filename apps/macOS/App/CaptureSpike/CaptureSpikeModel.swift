#if DEBUG
import AVFoundation
import EarshotCore
import Foundation
import Observation

/// State and actions for the Capture Spike window. The capture itself runs off
/// the main actor: starting can block on a system permission prompt.
@MainActor
@Observable
final class CaptureSpikeModel {
    enum State {
        case idle, starting
        case recording(since: Date)
        case stopping
        case finished(CaptureAnalysisResult, folder: URL)
        case failed(String)
    }

    var mode: CaptureMode = .call
    private(set) var state: State = .idle
    private(set) var nearLevel = AudioLevel.silent
    private(set) var farLevel = AudioLevel.silent
    private(set) var inputEntries: [InputDeviceEntry] = []
    /// Bound to the picker. Never changed automatically once set.
    var selectedInputUID: String?
    private(set) var outputName = "none"
    /// Call mode only: whether the operator plays pings. Off skips the alignment probe.
    var pingsPlayed = true
    private(set) var microphonePermission = "unknown"
    private(set) var toneOn = false
    private(set) var toneIntervals: [ClosedRange<Double>] = []
    private(set) var elapsedSeconds = 0.0

    @ObservationIgnored private var capture: AudioCapture?
    @ObservationIgnored private var captureFolder: URL?
    @ObservationIgnored private var toneStart: Double?
    @ObservationIgnored private let tone = TestTonePlayer()
    @ObservationIgnored private var devices: [AudioDeviceInfo] = []
    @ObservationIgnored private var defaultInputUID: String?
    @ObservationIgnored private var lastKnownInputNames: [String: String] = [:]
    @ObservationIgnored private var observer: AudioDeviceObserver?
    /// Set when the window closes while the capture is starting: the capture is stopped as soon as it runs.
    @ObservationIgnored private var stopWhenStarted = false

    var selectedInputName: String? { selectedInputUID.flatMap { lastKnownInputNames[$0] } }

    var canChangeSettings: Bool {
        switch state {
        case .idle, .finished, .failed: return true
        case .starting, .recording, .stopping: return false
        }
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    var canStart: Bool { canChangeSettings }

    // MARK: Window lifecycle

    func appear() {
        tone.prepare()
        if observer == nil {
            observer = AudioDeviceObserver { [weak self] in self?.refreshDevices() }
        }
        refreshDevices()
    }

    /// The window closed: the capture stops with it, so the microphone is not
    /// left running behind a window nobody can see.
    func disappear() {
        tone.stop()
        toneOn = false
        observer?.invalidate()
        observer = nil
        switch state {
        case .recording:
            stop()
        case .starting:
            stopWhenStarted = true
        case .idle, .stopping, .finished, .failed:
            break
        }
    }

    func refreshDevices() {
        devices = CoreAudioHAL.allDevices()
        defaultInputUID = CoreAudioHAL.defaultInputDevice().flatMap { try? CoreAudioHAL.deviceUID($0) }
        let pickable = InputDeviceChoice.pickable(devices)
        for device in pickable { lastKnownInputNames[device.uid] = device.name }
        selectedInputUID = InputDeviceChoice.reconcile(current: selectedInputUID, pickable: pickable,
                                                       defaultUID: defaultInputUID)
        inputEntries = InputDeviceChoice.entries(pickable: pickable, selection: selectedInputUID,
                                                 defaultUID: defaultInputUID, lastKnownName: selectedInputName)
        outputName = CoreAudioHAL.defaultOutputDevice().flatMap { try? CoreAudioHAL.deviceName($0) } ?? "none"
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphonePermission = "allowed"
        case .notDetermined: microphonePermission = "not asked yet"
        case .denied: microphonePermission = "denied"
        case .restricted: microphonePermission = "restricted"
        @unknown default: microphonePermission = "unknown"
        }
    }

    // MARK: Start

    func start() {
        guard canStart else { return }
        state = .starting
        nearLevel = .silent
        farLevel = .silent
        stopWhenStarted = false
        toneIntervals = []
        toneStart = nil
        toneOn = false
        elapsedSeconds = 0
        let microphone: MicrophoneChoice = selectedInputUID.map {
            .device(uid: $0, name: selectedInputName ?? "the chosen input")
        } ?? .systemDefault
        let mode = self.mode
        Task { @MainActor in
            await self.runStart(mode: mode, microphone: microphone)
        }
    }

    private func runStart(mode: CaptureMode, microphone: MicrophoneChoice) async {
        guard await Self.ensureMicrophoneAccess() else {
            refreshDevices()
            state = .failed(AudioCaptureError.microphoneNotAuthorized.description)
            return
        }
        refreshDevices()
        do {
            let folder = try Self.makeFolder()
            let capture = AudioCapture(configuration: AudioCapture.Configuration(
                mode: mode, microphone: microphone, output: .flacFiles(folder: folder), onInputLost: nil))
            do {
                try await Task.detached(priority: .userInitiated) {
                    try capture.start()
                }.value
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            self.capture = capture
            self.captureFolder = folder
            state = .recording(since: Date())
            if stopWhenStarted {
                stopWhenStarted = false
                stop()
            }
        } catch {
            state = .failed(Self.describe(error))
            refreshDevices()
        }
    }

    nonisolated private static func ensureMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    nonisolated private static func makeFolder() throws -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let parent = support.appendingPathComponent("CaptureSpike", isDirectory: true)
        let folder = try MeetingFolder.create(in: parent, startedAt: Date(), title: "spike", timeZone: .current)
        return folder.url
    }

    // MARK: Stop

    func stop() {
        guard case .recording = state, let capture, let folder = captureFolder else { return }
        closeToneInterval()
        tone.setEnabled(false)
        toneOn = false
        state = .stopping
        let isCall = mode == .call
        let intervals = toneIntervals
        let measureAlignment = !isCall || pingsPlayed
        let mode = self.mode
        let baseHeader: [(String, String)] = [
            ("app", AppInfo.version()),
            ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
        ]
        Task { @MainActor in
            do {
                let result = try await Task.detached(priority: .userInitiated) { () throws -> CaptureAnalysisResult in
                    let output = try capture.stop()
                    let header = baseHeader
                        + output.devices.lines(mode: mode).map { ($0.key, $0.value) }
                    return try CaptureAnalysis.analyze(
                        folder: folder, isCall: isCall,
                        toneIntervals: intervals, header: header,
                        diagnostics: output.diagnostics.map { ($0.key, $0.value) },
                        measureAlignment: measureAlignment)
                }.value
                self.state = .finished(result, folder: folder)
            } catch {
                self.state = .failed(Self.describe(error))
            }
            self.capture = nil
        }
    }

    nonisolated private static func describe(_ error: Error) -> String {
        if let selection = error as? InputSelectionError { return selection.description }
        if let start = error as? MacRecordingStartError { return start.message }
        if let known = error as? AudioCaptureError { return known.description }
        if let hal = error as? HALError { return hal.description }
        if let file = error as? ChannelFileError { return file.description }
        return "The capture failed: \(error.localizedDescription)"
    }

    // MARK: Live updates

    /// Called about 10 times a second while the window is open.
    func poll() {
        guard case .recording(let since) = state, let capture else { return }
        elapsedSeconds = Date().timeIntervalSince(since)
        let levels = capture.takeLevels()
        if let near = levels[.near] { nearLevel = near }
        if let far = levels[.far] { farLevel = far }
    }

    // MARK: Test tone

    func setTone(_ on: Bool) {
        guard isRecording, on != toneOn else { return }
        if on {
            toneStart = secondsIntoRecording()
        } else {
            closeToneInterval()
        }
        toneOn = on
        tone.setEnabled(on)
    }

    private func closeToneInterval() {
        guard let start = toneStart, let end = secondsIntoRecording(), end >= start else {
            toneStart = nil
            return
        }
        toneIntervals.append(start...end)
        toneStart = nil
    }

    private func secondsIntoRecording() -> Double? {
        guard let reference = capture?.referenceNanos else { return nil }
        let now = CoreAudioHAL.hostNanosNow()
        return now >= reference ? Double(now - reference) / 1e9 : 0
    }
}
#endif
