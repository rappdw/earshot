#if DEBUG
import EarshotCore
import Foundation

/// An in-memory PreferenceStore for the test model. The app tests cannot name
/// EarshotCore types, so the fakes live here, in Debug builds only.
final class MemoryPreferenceStore: PreferenceStore {
    private var values: [String: Any] = [:]

    func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

/// The meetings folder of a test model, changeable between passes.
@MainActor
final class MeetingsRootBox {
    var url: URL?

    init(_ url: URL?) { self.url = url }
}

/// The silence notifications a test model recorded (bodies only).
final class SilenceNotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ body: String) { lock.withLock { stored.append(body) } }
    var bodies: [String] { lock.withLock { stored } }
}

/// A MacCaptureInput that feeds 48 kHz sine waves through the real
/// RecorderChannelOutput and resampler, so a test exercises the whole path from
/// the capture's samples to the files without a microphone.
final class SyntheticCaptureInput: MacCaptureInput, @unchecked Sendable {
    private static let rate = 48_000.0

    private let lock = NSLock()
    private var outputs: [MeetingChannel: RecorderChannelOutput] = [:]
    private var positions: [MeetingChannel: Int] = [:]
    private var scripted: MacRecordingStartError?
    private var scriptedNotice: CallMicrophoneNotice?
    private var sink: (any MacCaptureSink)?
    private var otherAppMicrophone: String?
    private var switchScripted = false

    init() {}

    /// While a name is set, another app is using a microphone of that name.
    func setOtherAppMicrophone(_ name: String?) { lock.withLock { otherAppMicrophone = name } }

    /// The next switchMicrophone returns false without touching the sink.
    func failNextSwitch() { lock.withLock { switchScripted = true } }

    func audioActivity() -> AudioActivitySnapshot {
        guard let name = lock.withLock({ otherAppMicrophone }) else { return .empty }
        let devices = [
            AudioDeviceInfo(objectID: 1, uid: "test-microphone", name: "Test Microphone", inputStreamCount: 1),
            AudioDeviceInfo(objectID: 2, uid: name, name: name, inputStreamCount: 1),
        ]
        let process = AudioProcessInputUse(pid: 2, isRunningInput: true, isRunningOutput: true,
                                           inputDevices: [ReportedAudioDevice(uid: name)])
        return AudioActivitySnapshot(processes: [process], devices: devices, defaultUID: "test-microphone",
                                     ownPID: 1)
    }

    func switchMicrophone(to device: AudioDeviceInfo) -> Bool {
        let step = lock.withLock { () -> (fail: Bool, old: RecorderChannelOutput?, sink: (any MacCaptureSink)?) in
            let fail = switchScripted
            switchScripted = false
            return (fail, outputs[.near], sink)
        }
        guard !step.fail, let old = step.old, let sink = step.sink,
              let fresh = try? RecorderChannelOutput(channel: .near, inputRate: Self.rate, sink: sink) else {
            return false
        }
        try? old.finish()
        lock.withLock { outputs[.near] = fresh }
        sink.nearSourceChanged(gapFrames: 0)
        return true
    }

    /// The next startCapture throws `error`.
    func failNextStart(with error: MacRecordingStartError) { lock.withLock { scripted = error } }

    /// The next startCapture reports "No call microphone found" for `name` (nil clears it).
    func noticeOnNextStart(noCallMicrophone name: String?) {
        lock.withLock { scriptedNotice = name.map { .noCallMicrophone(deviceName: $0) } }
    }

    /// The next startCapture reports "More than one microphone is in use" for `name` (nil clears it).
    func noticeOnNextStart(severalInUse name: String?) {
        lock.withLock { scriptedNotice = name.map { .severalInUse(deviceName: $0) } }
    }

    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices {
        if let error = lock.withLock({ () -> MacRecordingStartError? in
            let current = scripted
            scripted = nil
            return current
        }) {
            throw error
        }
        var made: [MeetingChannel: RecorderChannelOutput] = [:]
        for track in CaptureLayout.tracks(for: mode) {
            made[track.channel] = try RecorderChannelOutput(channel: track.channel, inputRate: Self.rate, sink: sink)
        }
        let notice = lock.withLock { () -> CallMicrophoneNotice? in
            outputs = made
            positions = [:]
            self.sink = sink
            let current = scriptedNotice
            scriptedNotice = nil
            return current
        }
        return MacCaptureDevices(microphone: "Test Microphone", microphoneNotice: notice,
                                 microphoneUID: "test-microphone")
    }

    /// A sine for each track: near about 300 Hz, far about 1 kHz, amplitude 0.5.
    func push(seconds: Double) { push(seconds: seconds, silentNear: false) }

    /// As `push(seconds:)`; with `silentNear` the near track gets zeros.
    func push(seconds: Double, silentNear: Bool) {
        let targets = lock.withLock { outputs }
        let count = Int((seconds * Self.rate).rounded())
        for (channel, output) in targets {
            let frequency = channel == .near ? 300.0 : 1_000.0
            let start = lock.withLock { positions[channel] ?? 0 }
            var samples = [Float](repeating: 0, count: count)
            for index in 0..<count {
                if silentNear && channel == .near { continue }
                samples[index] = Float(0.5 * sin(2 * Double.pi * frequency * Double(start + index) / Self.rate))
            }
            lock.withLock { positions[channel] = start + count }
            // Fed in 10 ms pieces, as an IO callback would.
            let piece = Int(Self.rate / 100)
            var offset = 0
            while offset < count {
                let end = min(count, offset + piece)
                try? output.append(Array(samples[offset..<end]))
                offset = end
            }
        }
    }

    func stopCapture() {
        let targets = lock.withLock { () -> [RecorderChannelOutput] in
            let current = Array(outputs.values)
            outputs = [:]
            return current
        }
        for output in targets { try? output.finish() }
    }

    /// Drops everything without finishing it, as a crash would.
    func abandon() {
        lock.withLock { outputs = [:] }
    }
}

extension MacRecorderModel {
    /// A model on `staging` with the synthetic input, the real FLAC encoder, an
    /// in-memory preference store whose default context is `defaultContext`
    /// ("business", "personal" or nil), a meetings folder at `meetingsRoot`
    /// (changeable), a granted microphone permission and no sleep observer.
    static func forTesting(staging: URL, meetingsRoot: URL?, defaultContext: String?,
                           contextFolders: ContextFolderAccess? = nil) -> MacRecorderModel {
        let access = contextFolders ?? ContextFolderAccess.forTesting()
        let preferences = MemoryPreferenceStore()
        let context = defaultContext.flatMap { MeetingContext(rawValue: $0) }
        preferences.set(EarshotSettings(defaultContext: context).encoded(), forKey: PreferenceKey.settings)
        let input = SyntheticCaptureInput()
        let silenceBox = SilenceNotificationBox()
        let logger = AppLogger.app("recording-test")
        let stagingFolder = MacRecordingStaging(url: staging)
        let recorder = MacRecorder(
            staging: stagingFolder, input: input, clock: SystemClock(), timeZone: .current, logger: logger,
            onStopRequest: { _, _ in })
        let box = MeetingsRootBox(meetingsRoot)
        let model = MacRecorderModel(
            recorder: recorder, staging: stagingFolder, encoder: FLACFileEncoder(), preferences: preferences,
            clock: SystemClock(), timeZone: .current, logger: logger,
            layoutProvider: {
                box.url.map { root -> MeetingsLayout in
                    access.resolve()
                    return access.layout(meetingsFolder: root)
                }
            },
            noticeLayoutProvider: {
                box.url.map { root -> MeetingsLayout in
                    access.resolve()
                    return access.layout(meetingsFolder: root)
                }
            },
            onFolderLost: {},
            microphonePermission: { .granted },
            requestMicrophone: {},
            devices: { MicrophoneDevices(devices: [], defaultUID: nil) },
            notifySilence: { silenceBox.add($0.notificationBody) })
        model.syntheticInput = input
        model.silenceBox = silenceBox
        model.followTicksEnabled = false
        model.meetingsRootBox = box
        model.testPreferences = preferences
        return model
    }

    /// Sets the form's mode ("call" or "in-person"), title and destination
    /// (a context name, or nil for the meetings folder itself).
    func setFormForTesting(mode: String, title: String, context: String?) {
        form.mode = CaptureMode(rawValue: mode) ?? .call
        form.title = title
        chooseDestination(RecordingDestination(context.flatMap { MeetingContext(rawValue: $0) }))
    }

    /// Writes the default context ("business", "personal" or nil) into the test
    /// preferences; call menuOpened() to apply it.
    func setDefaultContextForTesting(_ name: String?) {
        let context = name.flatMap { MeetingContext(rawValue: $0) }
        testPreferences?.set(EarshotSettings(defaultContext: context).encoded(), forKey: PreferenceKey.settings)
    }

    /// Sets the form's title only.
    func setTitleForTesting(_ title: String) { form.title = title }

    /// "business", "personal" or "root".
    var destinationNameForTesting: String { form.destination.stagingFolderName }

    /// Picks the destination named "business", "personal" or "root". False for
    /// an unknown name, or while a recording is in progress.
    @discardableResult
    func chooseDestinationForTesting(_ name: String) -> Bool {
        guard let destination = RecordingDestination(stagingFolderName: name) else { return false }
        return chooseDestination(destination)
    }

    /// Feeds `seconds` of audio to every track of the running recording.
    func pushForTesting(seconds: Double) {
        syntheticInput?.push(seconds: seconds)
    }

    /// As above; with `silentNear` the near track gets zeros and the far track its sine.
    func pushForTesting(seconds: Double, silentNear: Bool) {
        syntheticInput?.push(seconds: seconds, silentNear: silentNear)
    }

    /// Runs one poll now, without the input check.
    func pollForTesting() { pollOnce(checkInputs: false) }

    /// The next start reports "No call microphone found; recording <name>."
    func setNextMicrophoneNoticeForTesting(noCallMicrophone name: String) {
        syntheticInput?.noticeOnNextStart(noCallMicrophone: name)
    }

    /// The next start reports "More than one microphone is in use; recording <name>."
    func setNextMicrophoneNoticeForTesting(severalInUse name: String) {
        syntheticInput?.noticeOnNextStart(severalInUse: name)
    }

    /// Another app is using a microphone called `name` (nil: none is).
    func setOtherAppMicrophoneForTesting(_ name: String?) {
        syntheticInput?.setOtherAppMicrophone(name)
    }

    /// The next switch of microphone fails.
    func failNextSwitchForTesting() { syntheticInput?.failNextSwitch() }

    /// Runs one follow as a poll tick does and waits for it.
    func followForTesting() async {
        startFollowIfIdle()
        await followTask?.value
    }

    /// Saves an explicit choice of the microphone `name`, as Settings does.
    func setMicrophoneChoiceForTesting(deviceName name: String) {
        guard let store = testPreferences else { return }
        MicrophoneChoice.device(uid: name, name: name).save(to: store)
    }

    /// The stored explicit choice's device name, nil for Automatic.
    var storedMicrophoneNameForTesting: String? {
        guard let store = testPreferences else { return nil }
        if case .device(_, let name) = MicrophoneChoice.load(from: store) { return name }
        return nil
    }

    /// Waits for the silence notification a poll started, if any.
    func settleSilenceNotificationForTesting() async { await silenceNotifyTask?.value }

    /// The bodies of the silence notifications posted so far.
    var silenceNotificationsForTesting: [String] { silenceBox?.bodies ?? [] }

    /// Drops the recorder and its input without stopping, as a crash would.
    func abandonForTesting() {
        syntheticInput?.abandon()
    }

    func setMeetingsRootForTesting(_ url: URL?) {
        meetingsRootBox?.url = url
    }

    /// "idle", "starting", "recording" or "saving".
    var activityName: String {
        switch activity {
        case .idle: return "idle"
        case .starting: return "starting"
        case .recording: return "recording"
        case .saving: return "saving"
        }
    }

    /// The form's title now.
    var formTitleForTesting: String { form.title }

    /// The menu-bar symbol now.
    var symbolNameForTesting: String { appearance.symbolName }

    /// Makes the next start fail with the message of `.microphoneNotConnected(name:)`.
    func failNextStartForTesting(microphoneName: String) {
        syntheticInput?.failNextStart(with: .microphoneNotConnected(name: microphoneName))
    }
}
#endif
