import AppKit
import AVFoundation
import CoreAudio
import EarshotCore
import Foundation
import Observation

/// Lets the recorder, built first, reach the model, built second.
private final class MacStopRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: MacRecorderModel?

    func set(_ model: MacRecorderModel) { lock.withLock { self.model = model } }

    func fire(reason: RecordingStopReason, notice: MacRecordingNotice) {
        let target = lock.withLock { model }
        Task { @MainActor in await target?.stopTapped(reason: reason, notice: notice) }
    }
}

/// The devices the menu's microphone line is read from.
struct MicrophoneDevices {
    var devices: [AudioDeviceInfo]
    var defaultUID: String?
}

/// How the model reaches notifications for the end-of-call question.
struct CallEndNotifier: Sendable {
    /// Category, delegate, and clearing a leftover notification.
    var prepare: @Sendable () async -> Void
    var post: @Sendable (_ questionID: String) async -> Void
    var withdraw: @Sendable () async -> Void

    static let none = CallEndNotifier(prepare: {}, post: { _ in }, withdraw: {})
    static let system = CallEndNotifier(
        prepare: { await MacNotifications.prepareCallEnd() },
        post: { await MacNotifications.post(callEndQuestion: $0) },
        withdraw: { MacNotifications.withdrawCallEnd() })
}

/// State and actions behind the menu-bar item. The decisions are in EarshotCore;
/// capture start, stop, finishing and delivery run off the main actor.
@MainActor @Observable
final class MacRecorderModel {
    var form: RecorderForm
    private(set) var activity: RecorderActivity = .idle
    private(set) var startErrorText: String?
    /// Finished recordings still in the app container.
    private(set) var waitingCount = 0
    private(set) var isRecovering = true
    /// The Automatic line for the running recording, nil when there is none.
    private(set) var microphoneNoticeText: String?
    /// The silent-microphone warning of the running recording, nil when there is none.
    private(set) var silenceWarningText: String?
    /// Explicit choice, near silent, another app on a different microphone: the
    /// microphone the "Switch to" button names. nil when there is no offer.
    private(set) var microphoneOfferName: String?
    /// CallEndText.line while an end-of-call question is open, else nil.
    private(set) var callEndQuestionText: String?
    /// The open end-of-call question's id, else nil.
    private(set) var callEndQuestionID: String?
    private(set) var microphoneSnapshot = MicrophoneDevices(devices: [], defaultUID: nil)
    private(set) var microphoneChoice: MicrophoneChoice
    /// The menu's microphone line; follows the form's mode.
    var microphoneSummary: String {
        MicrophoneChoice.summary(devices: microphoneSnapshot.devices, choice: microphoneChoice,
                                 defaultUID: microphoneSnapshot.defaultUID, mode: form.mode)
    }
    /// The last delivery pass found no usable meetings folder.
    private(set) var folderUnavailable = false
    /// Why the last recording stopped, or that one was recovered.
    private var eventNotice: MacRecordingNotice?
    /// The state of delivery: waiting for the meetings folder, or a move that failed.
    private var deliveryNotice: MacRecordingNotice?
    /// The layout the record panel's line is read from; set at menu open, Start and each delivery pass.
    private(set) var noticeLayout: MeetingsLayout?
    /// The last delivery pass left a recording staged because its context folder cannot be reached.
    private(set) var waitsForContextFolder = false

    let recorder: MacRecorder
    private let staging: MacRecordingStaging
    private let encoder: any FLACEncoding
    private let preferences: any PreferenceStore
    private let clock: any Clock
    private let timeZone: TimeZone
    private let logger: AppLogger
    private let layoutProvider: @MainActor () -> MeetingsLayout?
    private let noticeLayoutProvider: @MainActor () -> MeetingsLayout?
    private let onFolderLost: @MainActor () -> Void
    private let microphonePermission: @MainActor () -> MicrophonePermission
    private let requestMicrophone: @MainActor () async -> Void
    private let devices: @MainActor () -> MicrophoneDevices
    private let notifySilence: @Sendable (MacRecordingWarning) async -> Void
    private let callEndNotifier: CallEndNotifier

    private struct PendingStop {
        let reason: RecordingStopReason
        let notice: MacRecordingNotice?
    }

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private(set) var startTask: Task<Void, Never>?
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    @ObservationIgnored private(set) var silenceNotifyTask: Task<Void, Never>?
    @ObservationIgnored private(set) var followTask: Task<Void, Never>?
    /// The last notification work for the end-of-call question; each piece waits for the one before.
    @ObservationIgnored private(set) var callEndNotifyTask: Task<Void, Never>?
    /// The question id a notification was last posted for, nil when none stands.
    @ObservationIgnored private var postedCallEndID: String?
    @ObservationIgnored private var deliveryTask: Task<Void, Never>?
    @ObservationIgnored private var deliverAgain = false
    @ObservationIgnored private var orphanNoticeShown = false
    @ObservationIgnored private var pendingStop: PendingStop?
    @ObservationIgnored private var sleepObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var mountObserver: (any NSObjectProtocol)?
    /// Called at the end of every delivery pass (transcription runs a pass then).
    @ObservationIgnored var onDeliveryPassFinished: (@MainActor () -> Void)?
    /// Called at the end of a stop that saved a recording.
    @ObservationIgnored var onRecordingSaved: (@MainActor () -> Void)?
    /// Called first in performStart, before the microphone check: playback stops here.
    @ObservationIgnored var onWillStartRecording: (@MainActor () -> Void)?
    /// Called on the main actor after a start failed, once per failure, after
    /// startErrorText is set and activity is idle. Set by live() and forTesting().
    @ObservationIgnored var onStartFailed: (@MainActor (MacStartFailureAlert) -> Void)?
    #if DEBUG
    /// The synthetic input of a test model, so a test can feed it audio.
    @ObservationIgnored var syntheticInput: SyntheticCaptureInput?
    /// The meetings folder a test model delivers into.
    @ObservationIgnored var meetingsRootBox: MeetingsRootBox?
    /// The preference store of a test model, so a test can change the settings.
    @ObservationIgnored var testPreferences: MemoryPreferenceStore?
    /// False in a test model: the poll loop does not follow on its own, so a
    /// test drives every follow through followForTesting().
    @ObservationIgnored var followTicksEnabled = true
    /// The silence notifications a test model recorded instead of posting.
    @ObservationIgnored var silenceBox: SilenceNotificationBox?
    /// The clock of a test model; a test moves it forward.
    @ObservationIgnored var testClock: TestClock?
    @ObservationIgnored var startFailureBox: StartFailureBox?
    @ObservationIgnored var microphonePermissionBox: MicrophonePermissionBox?
    /// What the test model's end-of-call notifier did.
    @ObservationIgnored var callEndBox: CallEndNotificationBox?
    #endif

    /// The record panel's line for the selected Save to destination, or nil.
    var contextFolderNoticeText: String? {
        noticeLayout.flatMap { ContextFolderNotice.recordLine(layout: $0, destination: form.destination) }
    }
    /// A delivery pass is running.
    var isDelivering: Bool { deliveryTask != nil }

    var appearance: MenuBarAppearance { MenuBarAppearance.of(activity) }
    /// Both lines when both apply: what happened to the recording, then where it is.
    var noticeText: String? {
        let lines = [eventNotice, deliveryNotice].compactMap { $0?.message }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
    /// Idle, and the launch recovery is done.
    var isIdle: Bool { activity == .idle && !isRecovering }
    var canStart: Bool { isIdle }
    /// The menu's "Save to" can be used: no recording is starting, running or saving.
    var canChooseDestination: Bool { activity == .idle }

    var canStop: Bool {
        if case .recording = activity { return true }
        return false
    }

    init(recorder: MacRecorder, staging: MacRecordingStaging, encoder: any FLACEncoding,
         preferences: any PreferenceStore, clock: any Clock, timeZone: TimeZone, logger: AppLogger,
         layoutProvider: @escaping @MainActor () -> MeetingsLayout?,
         noticeLayoutProvider: @escaping @MainActor () -> MeetingsLayout?,
         onFolderLost: @escaping @MainActor () -> Void,
         microphonePermission: @escaping @MainActor () -> MicrophonePermission,
         requestMicrophone: @escaping @MainActor () async -> Void,
         devices: @escaping @MainActor () -> MicrophoneDevices,
         notifySilence: @escaping @Sendable (MacRecordingWarning) async -> Void = { _ in },
         callEndNotifier: CallEndNotifier = .none) {
        self.recorder = recorder
        self.staging = staging
        self.encoder = encoder
        self.preferences = preferences
        self.clock = clock
        self.timeZone = timeZone
        self.logger = logger
        self.layoutProvider = layoutProvider
        self.noticeLayoutProvider = noticeLayoutProvider
        self.onFolderLost = onFolderLost
        self.microphonePermission = microphonePermission
        self.requestMicrophone = requestMicrophone
        self.devices = devices
        self.notifySilence = notifySilence
        self.callEndNotifier = callEndNotifier
        self.form = RecorderForm.initial(settings: StoredConfiguration.settings(in: preferences))
        self.microphoneChoice = MicrophoneChoice.load(from: preferences)
    }

    /// The app's model. Captures nothing and asks for no permission until Record.
    static func live(app: AppModel) -> MacRecorderModel {
        let logger = AppLogger.app("recording")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let staging = MacRecordingStaging(applicationSupport: support)
        let relay = MacStopRelay()
        let recorder = MacRecorder(
            staging: staging, input: MacAudioInput(), clock: SystemClock(), timeZone: .current, logger: logger,
            onStopRequest: { reason, notice in relay.fire(reason: reason, notice: notice) })
        let model = MacRecorderModel(
            recorder: recorder, staging: staging, encoder: FLACFileEncoder(),
            preferences: app.services.preferences, clock: SystemClock(), timeZone: .current, logger: logger,
            layoutProvider: { app.services.usableLayout() },
            noticeLayoutProvider: { app.services.contextLayout() },
            onFolderLost: { app.meetingsFolderLost() },
            microphonePermission: { MacRecorderModel.systemMicrophonePermission() },
            requestMicrophone: { await MacRecorderModel.requestSystemMicrophone() },
            devices: {
                let defaultUID = CoreAudioHAL.defaultInputDevice().flatMap { try? CoreAudioHAL.deviceUID($0) }
                return MicrophoneDevices(devices: CoreAudioHAL.allDevices(), defaultUID: defaultUID)
            },
            notifySilence: { await MacNotifications.post(silence: $0) },
            callEndNotifier: .system)
        relay.set(model)
        model.onStartFailed = { StartFailureAlertPresenter.show($0) }
        MacNotifications.callEndAnswerHandler = { [weak model] action, id in
            Task { await model?.notificationAnswered(actionIdentifier: action, questionID: id) }
        }
        app.onMeetingsFolderAvailable = { [weak model] in
            Task { await model?.deliverPass() }
        }
        model.observeSleep()
        model.observeContextFolderReturn()
        return model
    }

    nonisolated private static func systemMicrophonePermission() -> MicrophonePermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    nonisolated private static func requestSystemMicrophone() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
    }

    private func observeSleep() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.stopTapped(reason: .interrupted, notice: .macWentToSleep)
            }
        }
    }

    /// A recording that waits for a context folder is tried again when the app
    /// becomes active or a disk mounts.
    private func observeContextFolderReturn() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.deliverIfWaitingForContextFolder() }
        }
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.deliverIfWaitingForContextFolder() }
        }
    }

    /// Runs a delivery pass when a recording waits for a context folder. Returns after it.
    func deliverIfWaitingForContextFolder() async {
        guard waitsForContextFolder else { return }
        await deliverPass()
    }

    private func settings() -> EarshotSettings { StoredConfiguration.settings(in: preferences) }

    // MARK: Launch

    /// Finishes recordings a kill left behind, then delivers what is finished.
    /// Record is off until this returns.
    func launch() async {
        isRecovering = true
        let staging = self.staging
        let encoder = self.encoder
        let zone = self.timeZone
        let clock = self.clock
        let results = await Task.detached(priority: .utility) {
            MacRecordingFinisher.recover(in: staging, encoder: encoder, timeZone: zone, now: clock.now())
        }.value
        logger.info("launch recovered \(results.count) recordings")
        if results.contains(where: { $0.wasCutShort }) { eventNotice = .recoveredAfterClose }
        await deliverPass()
        isRecovering = false
    }

    /// The "Save to" picker's setter. Ignored while a recording is starting,
    /// running or saving.
    @discardableResult
    func chooseDestination(_ destination: RecordingDestination) -> Bool {
        form.choose(destination, locked: !canChooseDestination)
    }

    /// The menu opened: an untouched destination follows the settings, and the
    /// microphone line is read from the devices now.
    func menuOpened() {
        form.refresh(settings: settings(), locked: !canChooseDestination)
        microphoneSnapshot = devices()
        microphoneChoice = MicrophoneChoice.load(from: preferences)
        noticeLayout = noticeLayoutProvider()
    }

    // MARK: Record

    /// The Record button and Return in the form. Begins a start when
    /// MacRecordStart.closesMenuWindow says so and returns true; the menu window
    /// closes only then. Returns false and does nothing otherwise.
    @discardableResult
    func recordTapped() -> Bool {
        guard MacRecordStart.closesMenuWindow(canStart: canStart, startInProgress: startTask != nil) else {
            return false
        }
        startTask = Task { @MainActor in
            await self.performStart()
            self.startTask = nil
        }
        return true
    }

    /// Begins a start as recordTapped() does, and returns after it has started
    /// or failed. Returns at once when recordTapped() returns false.
    func startTapped() async {
        guard recordTapped(), let task = startTask else { return }
        await task.value
    }

    private func fail(_ error: MacRecordingStartError) {
        startErrorText = error.message
        activity = .idle
        onStartFailed?(MacRecordStart.failureAlert(for: error))
    }

    private func performStart() async {
        onWillStartRecording?()
        startErrorText = nil
        microphoneNoticeText = nil
        silenceWarningText = nil
        microphoneOfferName = nil
        callEndQuestionText = nil
        callEndQuestionID = nil
        eventNotice = nil
        pendingStop = nil
        var permission = microphonePermission()
        if MicrophoneGate.decide(permission) == .ask {
            await requestMicrophone()
            permission = microphonePermission()
        }
        guard MicrophoneGate.decide(permission) == .proceed else {
            fail(.microphoneDenied)
            return
        }
        let layout = layoutProvider()
        noticeLayout = layout ?? noticeLayout
        if let refusal = layout?.recordingRefusal(for: form.destination) {
            logger.info("start refused: context folder")
            fail(refusal)
            return
        }
        activity = .starting
        let request = MacRecordingRequest(mode: form.mode, title: form.title, destination: form.destination,
                                          microphone: MicrophoneChoice.load(from: preferences))
        let recorder = self.recorder
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<MeetingFolder, MacRecordingStartError> in
            do throws(MacRecordingStartError) {
                return .success(try recorder.start(request))
            } catch {
                return .failure(error)
            }
        }.value
        switch outcome {
        case .failure(let error):
            fail(error)
            return
        case .success:
            microphoneNoticeText = recorder.status().microphoneNotice?.message
            activity = .recording(elapsedSeconds: 0)
            if request.mode == .call {
                let notifier = callEndNotifier
                enqueueCallEndWork { await notifier.prepare() }
            }
            startPolling()
        }
        // A stop that was asked for while the capture was starting.
        if let pending = pendingStop {
            pendingStop = nil
            await stopTapped(reason: pending.reason, notice: pending.notice)
        }
    }

    // MARK: Poll

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                ticks += 1
                self.pollTick(ticks, watching: self.followsOnTick)
            }
        }
    }

    /// The poll loop's body: tick `ticks` polls, checks inputs on even ticks
    /// and, when `watching`, starts a look every 4th tick (about every
    /// MacRecorder.followIntervalSeconds).
    func pollTick(_ ticks: Int, watching: Bool) {
        pollOnce(checkInputs: ticks % 2 == 0)
        if watching, ticks % (MacRecorder.followIntervalSeconds * 2) == 0 {
            startFollowIfIdle()
        }
    }

    private var followsOnTick: Bool {
        #if DEBUG
        return followTicksEnabled
        #else
        return true
        #endif
    }

    /// Asks the recorder to look at other apps' audio (to follow the microphone
    /// and to watch for the call's end) off the main actor. One look at a time;
    /// the recorder decides whether to read the HAL.
    func startFollowIfIdle() {
        guard followTask == nil, case .recording = activity else { return }
        let recorder = self.recorder
        followTask = Task { [weak self] in
            await Task.detached { recorder.watchCall() }.value
            guard !Task.isCancelled, let self else { return }
            self.followTask = nil
            self.pollOnce(checkInputs: false)
        }
    }

    /// The "Switch to" button: moves this recording to the offered microphone.
    /// The stored setting is not changed.
    func useOfferedMicrophone() async {
        guard case .recording = activity else { return }
        let recorder = self.recorder
        _ = await Task.detached { recorder.useOfferedMicrophone() }.value
        pollOnce(checkInputs: false)
    }

    func pollOnce(checkInputs: Bool) {
        let status = recorder.status()
        if case .recording = activity, status.phase == .recording {
            activity = .recording(elapsedSeconds: status.elapsedSeconds)
            let warning = status.silenceWarning?.message
            if warning != nil, silenceWarningText == nil { logger.info("near channel silent for 30 s") }
            silenceWarningText = warning
            microphoneNoticeText = status.microphoneNotice?.message
            microphoneOfferName = status.microphoneOffer
            applyCallEndQuestion(status.callEndQuestion)
            if let silence = recorder.takeSilenceNotification() {
                let notify = notifySilence
                silenceNotifyTask = Task { await notify(silence) }
            }
        }
        if checkInputs { recorder.checkInputs() }
    }

    // MARK: End-of-call question

    /// Runs `work` after the notification work already queued, so a withdrawal
    /// never overtakes the post it withdraws.
    private func enqueueCallEndWork(_ work: @escaping @Sendable () async -> Void) {
        let previous = callEndNotifyTask
        callEndNotifyTask = Task {
            await previous?.value
            await work()
        }
    }

    /// Shows the recorder's open question, and posts or withdraws its notification.
    private func applyCallEndQuestion(_ id: String?) {
        callEndQuestionID = id
        callEndQuestionText = id == nil ? nil : CallEndText.line
        guard id != postedCallEndID else { return }
        let notifier = callEndNotifier
        if postedCallEndID != nil {
            enqueueCallEndWork { await notifier.withdraw() }
        }
        if let id {
            enqueueCallEndWork { await notifier.post(id) }
        }
        postedCallEndID = id
    }

    /// Menu "Stop" under the question: stops as the Stop button does.
    func callEndStopTapped() async {
        guard case .recording = activity, let id = callEndQuestionID else { return }
        await apply(.stop, questionID: id)
    }

    /// Menu "Keep Recording".
    func callEndKeepTapped() {
        guard case .recording = activity, let id = callEndQuestionID else { return }
        _ = recorder.answerCallEnd(.keep, questionID: id)
        pollOnce(checkInputs: false)
    }

    /// A notification action. The default and dismiss actions are not answers.
    func notificationAnswered(actionIdentifier: String, questionID: String) async {
        guard let answer = CallEndAnswer(actionIdentifier: actionIdentifier) else { return }
        await apply(answer, questionID: questionID)
    }

    private func apply(_ answer: CallEndAnswer, questionID: String) async {
        let outcome = recorder.answerCallEnd(answer, questionID: questionID)
        switch outcome {
        case .stopRecording:
            await stopTapped()
        case .keptRecording:
            pollOnce(checkInputs: false)
        case .ignored:
            break
        }
    }

    // MARK: Stop

    private struct StopOutcome: Sendable {
        let result: MacRecordingStopResult
        let finished: MacFinishOutcome?
    }

    /// Stops a running recording, finishes it and delivers it. Returns when all
    /// of that is done. A second call joins the first.
    func stopTapped(reason: RecordingStopReason = .manual, notice: MacRecordingNotice? = nil) async {
        if let running = stopTask {
            await running.value
            return
        }
        switch activity {
        case .starting:
            if pendingStop == nil { pendingStop = PendingStop(reason: reason, notice: notice) }
            return
        case .recording:
            break
        case .idle, .saving:
            return
        }
        let task = Task { @MainActor in
            await self.performStop(reason: reason, notice: notice)
            self.stopTask = nil
        }
        stopTask = task
        await task.value
    }

    private func performStop(reason: RecordingStopReason, notice stopNotice: MacRecordingNotice?) async {
        activity = .saving
        pollTask?.cancel()
        pollTask = nil
        followTask?.cancel()
        followTask = nil
        let recorder = self.recorder
        let encoder = self.encoder
        let zone = self.timeZone
        let clock = self.clock
        let outcome = await Task.detached(priority: .userInitiated) { () -> StopOutcome in
            let result = recorder.stop(reason: reason, notice: stopNotice)
            guard case .saved(let folder, _, _, _) = result else { return StopOutcome(result: result, finished: nil) }
            let finished = try? MacRecordingFinisher.finish(folder, encoder: encoder, timeZone: zone, now: clock.now())
            return StopOutcome(result: result, finished: finished)
        }.value
        switch outcome.result {
        case .saved(_, let frames, let savedReason, let savedNotice):
            logger.info("stopped, frames \(frames), reason \(savedReason)")
            eventNotice = savedNotice
            switch outcome.finished {
            case .finished?: logger.info("finish done")
            case .discarded?: logger.info("finish discarded")
            case .alreadyFinished?: logger.info("finish found nothing to do")
            case nil: logger.error("finish failed; the next launch repeats it")
            }
        case .discarded:
            logger.info("stopped, nothing recorded")
        case .notRecording:
            logger.info("stop found no recording")
        }
        callEndQuestionText = nil
        callEndQuestionID = nil
        if postedCallEndID != nil {
            postedCallEndID = nil
            let notifier = callEndNotifier
            enqueueCallEndWork { await notifier.withdraw() }
        }
        await callEndNotifyTask?.value
        await deliverPass()
        form.recordingEnded()
        microphoneNoticeText = nil
        silenceWarningText = nil
        microphoneOfferName = nil
        activity = .idle
        if case .saved = outcome.result { onRecordingSaved?() }
    }

    // MARK: Delivery

    /// Moves finished recordings into the meetings folder, re-resolving its
    /// bookmark first. Returns when every request made so far is done; a
    /// request made during a pass runs another pass.
    func deliverPass() async {
        if let running = deliveryTask {
            deliverAgain = true
            await running.value
            return
        }
        let task = Task { @MainActor in
            repeat {
                self.deliverAgain = false
                await self.runDeliveryPass()
            } while self.deliverAgain
            self.deliveryTask = nil
        }
        deliveryTask = task
        await task.value
    }

    private func runDeliveryPass() async {
        let layout: MeetingsLayout? = layoutProvider()
        if let layout { noticeLayout = layout }
        let staging = self.staging
        let report = await Task.detached(priority: .utility) {
            RecordingDelivery.deliverAll(from: staging, to: layout)
        }.value
        waitingCount = report.waitingCount
        waitsForContextFolder = !report.unavailableContexts.isEmpty
        logger.info("delivery delivered \(report.delivered.count), waiting \(report.waitingCount), failed \(report.failedCount), waiting for a context folder \(report.unavailableContexts.count)")
        folderUnavailable = report.folderUnavailable
        if report.folderUnavailable { onFolderLost() }
        if report.failedCount > 0 {
            deliveryNotice = .deliveryFailed
        } else if report.folderUnavailable {
            deliveryNotice = .waitingForMeetingsFolder
        } else if waitsForContextFolder {
            deliveryNotice = .waitingForContextFolder
        } else if report.orphanedCount > 0, !orphanNoticeShown {
            // Said once per run; after that the pass only logs it.
            orphanNoticeShown = true
            deliveryNotice = .unfinishedCopyKept
        } else {
            deliveryNotice = nil
        }
        if report.orphanedCount > 0 { logger.error("incoming folders without a source \(report.orphanedCount)") }
        onDeliveryPassFinished?()
    }

    // MARK: Quit

    /// Called before the app terminates: finishes what is running so nothing is
    /// left for the next launch. Quit and a Mac going to sleep save with
    /// stop_reason "interrupted".
    func prepareForQuit() async {
        if let starting = startTask { await starting.value }
        await stopTapped(reason: .interrupted)
        if let delivering = deliveryTask { await delivering.value }
    }
}
