import AVFAudio
import EarshotCore
import Foundation
import Observation
import UIKit

struct RecordingRow: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dateText: String
    let durationText: String
    let statusText: String
    /// The meeting folder's name, the key of its transcription status.
    let folderName: String
    let hasTranscript: Bool
    let hasNotes: Bool
    /// Rename, delete and the meeting screen are offered.
    let canEdit: Bool
    /// The meeting has a transcript and its channel audio was removed.
    let audioRemoved: Bool
    /// The folder has far_remote or near_me audio.
    let hasAudio: Bool
    /// The folder has a .earmark.json.
    let hasTranscriptionJob: Bool
    /// "Business", "Personal" or "".
    let contextText: String
    /// The meeting is a link item (no recording, never any audio).
    let isLink: Bool
    /// "Link" for a link item, else "".
    let kindText: String
}

/// One entry of a row's long-press menu, as Foundation values.
struct RowMenuItem: Identifiable, Equatable {
    /// The action's raw value.
    let id: String
    let title: String
    let systemImage: String
    let isDestructive: Bool
    let isEnabled: Bool
}

/// Where the microphone permission comes from. Tests pass fixed answers.
struct MicrophoneAccess: Sendable {
    let current: @MainActor @Sendable () -> MicrophonePermission
    let request: @MainActor @Sendable () async -> Void

    static let system = MicrophoneAccess(
        current: {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            case .undetermined: return .undetermined
            @unknown default: return .undetermined
            }
        },
        request: { _ = await AVAudioApplication.requestRecordPermission() })
}

/// Free storage, read in the app layer. The recorder asks once when a recording
/// starts and then every 10 s of audio. The two overrides exist for the device
/// check of low storage (DEBUG builds only set them).
final class FreeSpaceReader: @unchecked Sendable {
    private let lock = NSLock()
    private let source: @Sendable () -> Int64?
    private let fixed: Int64?
    private let afterStart: Int64?
    private var checks = 0

    init(source: @escaping @Sendable () -> Int64?, fixed: Int64? = nil, afterStart: Int64? = nil) {
        self.source = source
        self.fixed = fixed
        self.afterStart = afterStart
    }

    /// The free bytes on the volume holding `url`, for important usage.
    static func volumeFreeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func read() -> Int64? {
        let number = lock.withLock { () -> Int in
            checks += 1
            return checks
        }
        if number > 1, let afterStart { return afterStart }
        if let fixed { return fixed }
        return source()
    }

    /// The next read is a recording's start check.
    func reset() { lock.withLock { checks = 0 } }
}

/// Lets the recorder, built first, reach the model, built second.
private final class StopRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: RecorderModel?

    func set(_ model: RecorderModel) { lock.withLock { self.model = model } }

    func fire() {
        let target = lock.withLock { model }
        Task { @MainActor in await target?.stopTapped() }
    }
}

@MainActor @Observable
final class RecorderModel {
    var titleText = ""
    private(set) var phaseName = RecordingPhaseName.idle.rawValue
    private(set) var elapsedText = RecordingTimeText.elapsed(0)
    private(set) var levelFraction = 0.0
    private(set) var startErrorText: String?
    private(set) var microphoneDenied = false
    private(set) var isFinishing = false
    private(set) var isRecovering = false
    private(set) var rows: [RecordingRow] = []
    /// What the recorder says about the recording now.
    private var recorderNotice: RecordingNotice?
    /// Why the last recording stopped, or that one was recovered.
    private var lastNotice: RecordingNotice?

    let recorder: MeetingRecorder
    let root: URL
    private let encoder: any FLACEncoding
    private let access: MicrophoneAccess
    private let freeSpace: FreeSpaceReader
    private let timeZone: TimeZone
    private let logger: AppLogger
    /// Where the next recording goes (step 24f): sticky, locked while recording.
    private var contextChoice: RecordingChoice<MeetingContext>
    @ObservationIgnored private let settings: @Sendable () -> EarshotSettings
    #if DEBUG
    /// The default context of a test model.
    @ObservationIgnored var defaultContextBox: DefaultContextBox?
    #endif
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Called once at the end of finish(_:) for a stopped recording, after its FLAC exists.
    @ObservationIgnored var onRecordingSaved: (@MainActor () -> Void)?
    /// Called at the end of launch recovery.
    @ObservationIgnored var onRecordingsChanged: (@MainActor () -> Void)?
    /// Called in startTapped() right after the start is allowed, before anything
    /// else happens: playback stops here, so its audio session is released first.
    @ObservationIgnored var onWillStartRecording: (@MainActor () -> Void)?

    var noticeText: String? { (recorderNotice ?? lastNotice)?.message }
    var canStart: Bool { phaseName == RecordingPhaseName.idle.rawValue && !isFinishing && !isRecovering }
    var canPause: Bool { phaseName == RecordingPhaseName.recording.rawValue }
    var canResume: Bool {
        phaseName == RecordingPhaseName.paused.rawValue || phaseName == RecordingPhaseName.interrupted.rawValue
    }
    var canStop: Bool { phaseName != RecordingPhaseName.idle.rawValue }

    /// What the record panel shows now.
    var panel: RecordPanel {
        RecordPanel(phase: RecordingPhaseName(rawValue: phaseName) ?? .idle,
                    canStart: canStart, canPause: canPause, canResume: canResume, canStop: canStop)
    }

    /// "business" or "personal".
    var contextName: String { contextChoice.value.rawValue }
    /// The selector can be used: the recorder is idle.
    var canChooseContext: Bool { phaseName == RecordingPhaseName.idle.rawValue }
    var contextChoices: [ContextChoiceItem] { ContextChoiceItem.all }

    /// Ignored for an unknown name, or while a recording is in progress.
    func chooseContext(named name: String) {
        guard let context = MeetingContext(rawValue: name) else { return }
        contextChoice.choose(context, locked: !canChooseContext)
    }

    /// An untouched selector follows the settings; nothing while recording.
    func refreshContext() {
        contextChoice.refresh(start: RecordingChoices.phoneStart(settings()), locked: !canChooseContext)
    }

    init(root: URL, recorder: MeetingRecorder, encoder: any FLACEncoding, access: MicrophoneAccess,
         freeSpace: FreeSpaceReader, timeZone: TimeZone, logger: AppLogger,
         settings: @escaping @Sendable () -> EarshotSettings) {
        self.root = root
        self.recorder = recorder
        self.encoder = encoder
        self.access = access
        self.freeSpace = freeSpace
        self.timeZone = timeZone
        self.logger = logger
        self.settings = settings
        self.contextChoice = RecordingChoice(start: RecordingChoices.phoneStart(settings()))
    }

    /// Builds the recorder around `input` and wires the stop relay.
    static func make(root: URL, input: any RecordingInput, encoder: any FLACEncoding,
                     access: MicrophoneAccess, freeSpace: FreeSpaceReader, logger: AppLogger,
                     timeZone: TimeZone = .current,
                     settings: @escaping @Sendable () -> EarshotSettings) -> RecorderModel {
        let relay = StopRelay()
        let recorder = MeetingRecorder(
            root: root, input: input, clock: SystemClock(), timeZone: timeZone,
            availableBytes: { freeSpace.read() },
            protectFolder: { try DeviceFileProtection.protectFolder($0) },
            logger: logger,
            onStopRequest: { _ in relay.fire() })
        let model = RecorderModel(root: root, recorder: recorder, encoder: encoder, access: access,
                                  freeSpace: freeSpace, timeZone: timeZone, logger: logger,
                                  settings: settings)
        relay.set(model)
        return model
    }

    /// The app's model. Makes no AVAudioSession call and asks for no permission.
    static func live() -> RecorderModel {
        let logger = AppLogger.app("recording")
        let root = PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try DeviceFileProtection.protectFolder(root)
        } catch {
            logger.error("meetings folder could not be protected")
        }
        let overrides = debugFreeSpaceOverrides()
        let freeSpace = FreeSpaceReader(source: { FreeSpaceReader.volumeFreeBytes(at: root) },
                                        fixed: overrides.fixed, afterStart: overrides.afterStart)
        let input = AudioEngineInput(logger: logger)
        let model = make(root: root, input: input, encoder: FLACFileEncoder(), access: .system,
                         freeSpace: freeSpace, logger: logger,
                         settings: { PhoneEarmarkAccess.currentSettings() })
        input.attach(model.recorder)
        AudioSessionEvents.register(recorder: model.recorder, logger: logger)
        model.beginLaunchRecovery()
        return model
    }

    private static func debugFreeSpaceOverrides() -> (fixed: Int64?, afterStart: Int64?) {
        #if DEBUG
        let defaults = UserDefaults.standard
        var fixed: Int64?
        var afterStart: Int64?
        if defaults.object(forKey: "earshot.debug.free-bytes") != nil {
            fixed = Int64(defaults.integer(forKey: "earshot.debug.free-bytes"))
        }
        if defaults.object(forKey: "earshot.debug.free-bytes-after-start") != nil {
            afterStart = Int64(defaults.integer(forKey: "earshot.debug.free-bytes-after-start"))
        }
        return (fixed, afterStart)
        #else
        return (nil, nil)
        #endif
    }

    // MARK: Launch

    /// Finishes recordings a kill left behind. The meetings root is already
    /// protected, and nothing can start until this is done.
    private func beginLaunchRecovery() {
        isRecovering = true
        Task { [weak self] in
            await self?.recoverAtLaunch()
        }
    }

    private func recoverAtLaunch() async {
        let background = BackgroundTaskBox()
        background.begin(name: "earshot recover recordings")
        let root = self.root
        let encoder = self.encoder
        let zone = self.timeZone
        let results = await Task.detached {
            RecordingFinisher.recover(in: root, excluding: nil, encoder: encoder, timeZone: zone)
        }.value
        background.end()
        if results.contains(where: { $0.wasCutShort }) { lastNotice = .recoveredAfterClose }
        isRecovering = false
        await refreshList()
        onRecordingsChanged?()
    }

    // MARK: Controls

    func startTapped() async {
        guard canStart else { return }
        onWillStartRecording?()
        startErrorText = nil
        lastNotice = nil
        var permission = access.current()
        if MicrophoneGate.decide(permission) == .ask {
            await access.request()
            permission = access.current()
        }
        guard MicrophoneGate.decide(permission) == .proceed else {
            microphoneDenied = true
            startErrorText = RecordingStartError.microphoneDenied.message
            return
        }
        freeSpace.reset()
        do {
            _ = try recorder.start(title: titleText, context: contextChoice.value)
        } catch let error as RecordingStartError {
            startErrorText = error.message
            microphoneDenied = false
            return
        } catch {
            startErrorText = RecordingStartError.couldNotStartMicrophone.message
            return
        }
        microphoneDenied = false
        startErrorText = nil
        refreshStatus()
        startPolling()
        await refreshList()
    }

    func pauseTapped() {
        recorder.pause()
        refreshStatus()
    }

    func resumeTapped() {
        recorder.resume()
        refreshStatus()
    }

    /// Call when the title field changes; a recording keeps the new title.
    func titleEdited() {
        recorder.setTitle(titleText)
    }

    /// Returns after finishing (the encode) completes. Once a recording has
    /// ended the title field is emptied, before any suspension, so text typed
    /// while it is finished is kept for the next recording. `recorder.stop()`
    /// has already written the title to meeting.json. Stop with nothing
    /// recording leaves the field alone.
    func stopTapped() async {
        let result = recorder.stop()
        switch result {
        case .saved, .discarded: titleText = ""
        case .notRecording: break
        }
        pollTask?.cancel()
        pollTask = nil
        freeSpace.reset()
        refreshStatus()
        switch result {
        case .notRecording:
            return
        case .discarded:
            await refreshList()
        case .saved(let folder, _, let reason):
            switch reason {
            case .lowStorage: lastNotice = .stoppedLowStorage
            case .recorderExited: lastNotice = .stoppedRecorderFailed
            case .manual, .interrupted: break
            }
            await finish(folder)
        }
    }

    private func finish(_ folder: MeetingFolder) async {
        isFinishing = true
        await refreshList()
        let background = BackgroundTaskBox()
        background.begin(name: "earshot finish recording")
        let encoder = self.encoder
        let zone = self.timeZone
        let outcome = await Task.detached {
            try? RecordingFinisher.finish(folder, encoder: encoder, timeZone: zone)
        }.value
        background.end()
        switch outcome {
        case .encoded?: logger.info("finish encoded")
        case .keptWAV?: logger.error("finish kept the WAV")
        case .discarded?: logger.info("finish discarded")
        case .alreadyFinished?: logger.info("finish found nothing to do")
        case nil: logger.error("finish failed")
        }
        isFinishing = false
        await refreshList()
        onRecordingSaved?()
    }

    // MARK: Status

    func refreshStatus() {
        let status = recorder.status()
        phaseName = status.phase.name.rawValue
        elapsedText = RecordingTimeText.elapsed(status.elapsedSeconds)
        recorderNotice = status.notice
        if status.phase == .idle {
            levelFraction = 0
            recorderNotice = nil
        } else {
            levelFraction = AudioLevel.meterFraction(recorder.takeLevel().rmsDB)
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                if UIApplication.shared.applicationState != .background { self.refreshStatus() }
                if self.recorder.status().phase == .idle { return }
            }
        }
    }

    // MARK: List

    func refreshList() async {
        let root = self.root
        let zone = self.timeZone
        let scan = await Task.detached {
            try? MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: zone).scan()
        }.value
        guard let scan else { return }
        let active = recorder.status()
        let recordingFolder: String? = active.phase != .idle ? active.folderName : nil
        rows = MeetingListRow.rows(from: scan, recordingFolder: recordingFolder).map { row in
            RecordingRow(id: row.id, title: row.title,
                         dateText: row.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "",
                         durationText: row.durationText, statusText: row.statusText, folderName: row.folderName,
                         hasTranscript: row.hasTranscript, hasNotes: row.hasNotes, canEdit: row.canEdit,
                         audioRemoved: row.audioRemoved, hasAudio: row.hasAudio,
                         hasTranscriptionJob: row.hasTranscriptionJob,
                         contextText: row.contextText, isLink: row.isLink, kindText: row.kindText)
        }
    }

    /// The meeting's files changed on disk (a transcript was stored, a job's
    /// state was cleared): scan the list again.
    func meetingFilesChanged(folderName: String) async {
        await refreshList()
    }

    /// The long-press menu of a row, from EarshotCore's MeetingRowMenu.
    func menuItems(for row: RecordingRow, transcriptionInFlight: Bool) -> [RowMenuItem] {
        MeetingRowMenu.items(
            canEdit: row.canEdit, hasTranscript: row.hasTranscript, hasAudio: row.hasAudio,
            hasTranscriptionJob: row.hasTranscriptionJob, transcriptionInFlight: transcriptionInFlight,
            recordingInProgress: phaseName != RecordingPhaseName.idle.rawValue
        ).map { item in
            RowMenuItem(id: item.action.rawValue, title: item.action.title,
                        systemImage: item.action.systemImage, isDestructive: item.action.isDestructive,
                        isEnabled: item.isEnabled)
        }
    }
}
