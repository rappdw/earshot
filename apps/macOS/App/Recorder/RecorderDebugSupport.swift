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

/// The failed starts a test model recorded instead of showing an alert.
@MainActor
final class StartFailureBox {
    private(set) var titles: [String] = []
    private(set) var messages: [String] = []

    func add(_ failure: MacStartFailureAlert) {
        titles.append(failure.title)
        messages.append(failure.message)
    }
}

/// The microphone permission of a test model: granted until denied.
@MainActor
final class MicrophonePermissionBox {
    var denied = false
}

/// The silence notifications a test model recorded (bodies only).
final class SilenceNotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ body: String) { lock.withLock { stored.append(body) } }
    var bodies: [String] { lock.withLock { stored } }
}

/// A clock that is the system clock plus an offset the test moves forward.
final class TestClock: Clock, @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    private var frozenBase: Date?

    /// The system clock plus the offset; after `freeze()`, a fixed base plus the offset.
    func now() -> Date {
        lock.withLock { (frozenBase ?? Date()).addingTimeInterval(offset) }
    }

    /// Stops real time from moving this clock: only `advance(by:)` does from now on.
    /// A test that asserts on time asks for this; other tests keep the system clock.
    func freeze() {
        lock.withLock {
            frozenBase = Date()
            offset = 0
        }
    }

    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        guard seconds.isFinite && seconds > 0 else { return }
        try await Task.sleep(for: .seconds(seconds))
    }

    func advance(by seconds: TimeInterval) { lock.withLock { offset += seconds } }
}

/// What the test model's end-of-call notifier did.
final class CallEndNotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = true
    private var preparedCount = 0
    private var postedIDs: [String] = []
    private var withdrawalCount = 0

    /// False mirrors MacNotifications' check: nothing is posted.
    var notificationsAllowed: Bool {
        get { lock.withLock { allowed } }
        set { lock.withLock { allowed = newValue } }
    }
    var prepared: Int { lock.withLock { preparedCount } }
    /// The question ids posted, only while notifications were allowed.
    var posted: [String] { lock.withLock { postedIDs } }
    var withdrawals: Int { lock.withLock { withdrawalCount } }

    func notePrepared() { lock.withLock { preparedCount += 1 } }
    func notePost(_ id: String) {
        lock.withLock { if allowed { postedIDs.append(id) } }
    }
    func noteWithdrawal() { lock.withLock { withdrawalCount += 1 } }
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
    private var otherAppPlaying = false
    private var reads = 0
    private var switchScripted = false

    init() {}

    /// While a name is set, another app is using a microphone of that name.
    func setOtherAppMicrophone(_ name: String?) { lock.withLock { otherAppMicrophone = name } }

    /// While set, and no microphone name is, another app plays audio without a microphone.
    func setOtherAppPlaying(_ playing: Bool) { lock.withLock { otherAppPlaying = playing } }

    /// How many times audioActivity was called.
    var activityReads: Int { lock.withLock { reads } }

    /// The next switchMicrophone returns false without touching the sink.
    func failNextSwitch() { lock.withLock { switchScripted = true } }

    func audioActivity() -> AudioActivitySnapshot {
        let state = lock.withLock { () -> (name: String?, playing: Bool) in
            reads += 1
            return (otherAppMicrophone, otherAppPlaying)
        }
        if state.name == nil, state.playing {
            let devices = [
                AudioDeviceInfo(objectID: 1, uid: "test-microphone", name: "Test Microphone", inputStreamCount: 1),
                AudioDeviceInfo(objectID: 2, uid: "other-microphone", name: "Other Microphone", inputStreamCount: 1),
            ]
            let player = AudioProcessInputUse(pid: 2, isRunningInput: false, isRunningOutput: true,
                                              inputDevices: [])
            return AudioActivitySnapshot(processes: [player], devices: devices, defaultUID: "test-microphone",
                                         ownPID: 1)
        }
        guard let name = state.name else { return .empty }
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
        let callEndBox = CallEndNotificationBox()
        let clock = TestClock()
        let failureBox = StartFailureBox()
        let permissionBox = MicrophonePermissionBox()
        let logger = AppLogger.app("recording-test")
        let stagingFolder = MacRecordingStaging(url: staging)
        let recorder = MacRecorder(
            staging: stagingFolder, input: input, clock: clock, timeZone: .current, logger: logger,
            onStopRequest: { _, _ in })
        let box = MeetingsRootBox(meetingsRoot)
        let model = MacRecorderModel(
            recorder: recorder, staging: stagingFolder, encoder: FLACFileEncoder(), preferences: preferences,
            clock: clock, timeZone: .current, logger: logger,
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
            microphonePermission: { permissionBox.denied ? .denied : .granted },
            requestMicrophone: {},
            devices: { MicrophoneDevices(devices: [], defaultUID: nil) },
            notifySilence: { silenceBox.add($0.notificationBody) },
            callEndNotifier: CallEndNotifier(
                prepare: { callEndBox.notePrepared() },
                post: { callEndBox.notePost($0) },
                withdraw: { callEndBox.noteWithdrawal() }))
        model.onStartFailed = { failureBox.add($0) }
        model.startFailureBox = failureBox
        model.microphonePermissionBox = permissionBox
        model.syntheticInput = input
        model.silenceBox = silenceBox
        model.testClock = clock
        model.callEndBox = callEndBox
        model.followTicksEnabled = false
        model.meetingsRootBox = box
        model.testPreferences = preferences
        return model
    }

    /// The titles and messages of the alerts a failed start would have shown.
    var startFailureTitlesForTesting: [String] { startFailureBox?.titles ?? [] }
    var startFailureMessagesForTesting: [String] { startFailureBox?.messages ?? [] }

    /// The microphone permission answers denied from now on.
    func denyMicrophoneForTesting() { microphonePermissionBox?.denied = true }

    /// Returns after the running start (if any) has finished.
    func settleStartForTesting() async { await startTask?.value }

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

    /// Fixes the test clock: real time no longer moves it, only passTimeForTesting does.
    func freezeClockForTesting() { testClock?.freeze() }

    /// Moves the clock `seconds` forward and feeds `seconds` of audio to every
    /// track, in one synchronous step (so the stall check never sees a gap).
    func passTimeForTesting(seconds: Double) {
        testClock?.advance(by: seconds)
        syntheticInput?.push(seconds: seconds)
    }

    /// Another app plays audio without a microphone (only while no microphone name is set).
    func setOtherAppPlayingForTesting(_ playing: Bool) {
        syntheticInput?.setOtherAppPlaying(playing)
    }

    /// How many times the input was asked for an activity snapshot.
    var activityReadsForTesting: Int { syntheticInput?.activityReads ?? 0 }

    /// Runs the poll loop's body for tick `n` with watching on, then waits for a look it started.
    func pollTickForTesting(_ n: Int) async {
        pollTick(n, watching: true)
        await followTask?.value
    }

    /// Waits for the posting and withdrawal work started so far.
    func settleCallEndNotificationsForTesting() async { await callEndNotifyTask?.value }

    /// The question ids the test notifier posted.
    var callEndPostedForTesting: [String] { callEndBox?.posted ?? [] }
    /// How many times the test notifier withdrew the notification.
    var callEndWithdrawalsForTesting: Int { callEndBox?.withdrawals ?? 0 }
    /// How many times the test notifier was prepared.
    var callEndPreparedForTesting: Int { callEndBox?.prepared ?? 0 }

    func setNotificationsAllowedForTesting(_ allowed: Bool) { callEndBox?.notificationsAllowed = allowed }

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
