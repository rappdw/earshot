import EarshotCore
import Foundation
import AppKit
import Observation

/// Holds the model weakly, for closures that must be Sendable.
final class TranscriptionRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: MacTranscriptionModel?

    func set(_ model: MacTranscriptionModel) { lock.withLock { self.model = model } }

    private func current() -> MacTranscriptionModel? { lock.withLock { model } }

    func itemChanged(_ item: MacTranscriptionItem) async {
        await MainActor.run {
            let model = self.current()
            model?.apply(item)
        }
    }

    func tokenRejected() async {
        await MainActor.run {
            let model = self.current()
            model?.onTokenRejected()
        }
    }

    func notified(_ notice: TranscriptReadyNotice) async {
        let identifier = notice.identifier
        await MainActor.run {
            let model = self.current()
            model?.noteNotification(identifier)
        }
    }
}

/// The observable wiring around EarshotCore's MacTranscriber. Thin: every
/// decision is in EarshotCore.
@MainActor @Observable
final class MacTranscriptionModel {
    /// A row as the views read it. Foundation types only.
    struct Row: Equatable, Identifiable {
        let id: String
        let title: String
        let startedAt: Date?
        let statusText: String
        let isFailure: Bool
        let canRetry: Bool
        let notices: [String]
        /// The status the text is made from; the library's row decides what to show.
        let status: TranscriptionStatus

        init(_ item: MacTranscriptionItem) {
            id = item.id
            status = item.status
            title = item.title
            startedAt = item.startedAt
            statusText = item.status.text(for: .mac)
            isFailure = item.status.canRetry
            canRetry = item.status.canRetry
            notices = item.notices
        }
    }

    /// Every row of this run, newest first.
    var rows: [Row] {
        items.values.sorted(by: MacTranscriptionItem.newestFirst).map(Row.init)
    }

    /// The three newest rows.
    var menuRows: [Row] {
        MacTranscriptionItem.menuItems(Array(items.values), limit: 3).map(Row.init)
    }

    /// The row for a meeting key, when this run has one.
    func row(id: String) -> Row? {
        items[id].map(Row.init)
    }

    private var items: [String: MacTranscriptionItem] = [:]
    private(set) var recordedNotificationIDs: [String] = []

    let transcriber: MacTranscriber
    /// The queue the transcriber drains; the library's delete adds job ids to it.
    let deletions: EarmarkDeletionQueue
    /// Asks earmark to load the summary model ahead of a summary (step 24q); nil in tests that have none.
    let warmer: SummaryWarmer?
    /// Called with the key when a row becomes Done.
    @ObservationIgnored var onRowDone: (@MainActor (String) -> Void)?
    private let isReady: @MainActor () -> Bool
    let onTokenRejected: @MainActor () -> Void
    private let askForNotifications: @Sendable () async -> Void
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var retryLoop: Task<Void, Never>?

    init(transcriber: MacTranscriber, deletions: EarmarkDeletionQueue, isReady: @escaping @MainActor () -> Bool,
         onTokenRejected: @escaping @MainActor () -> Void,
         askForNotifications: @escaping @Sendable () async -> Void, warmer: SummaryWarmer? = nil) {
        self.warmer = warmer
        self.transcriber = transcriber
        self.deletions = deletions
        self.isReady = isReady
        self.onTokenRejected = onTokenRejected
        self.askForNotifications = askForNotifications
    }

    // MARK: Wiring

    /// What the live and the test model share: a transcriber over `environment`
    /// parts the caller supplies, and the relay that brings its rows back.
    static func make(
        relay: TranscriptionRelay, support: URL,
        layout: @escaping @Sendable () async -> MeetingsLayout?,
        makeClient: @escaping @Sendable () async -> EarmarkClient?,
        settings: @escaping @Sendable () async -> EarshotSettings,
        notify: @escaping @Sendable (TranscriptReadyNotice) async -> Void,
        logger: AppLogger, deletionLogger: AppLogger,
        isReady: @escaping @MainActor () -> Bool,
        onTokenRejected: @escaping @MainActor () -> Void,
        askForNotifications: @escaping @Sendable () async -> Void,
        converter: any UploadAudioConverting = NoUploadConverter(),
        callAudio: any CallAudioReading = MacCallAudioReader(),
        warmer: SummaryWarmer? = nil
    ) -> MacTranscriptionModel {
        let deletions = EarmarkDeletionQueue(
            fileURL: MacTranscriptionLocation.deletionQueue(applicationSupport: support),
            clock: SystemClock(), logger: deletionLogger)
        let environment = MacTranscriberEnvironment(
            layout: layout, stagingDirectory: MacTranscriptionLocation.uploadStaging(applicationSupport: support),
            clock: SystemClock(), timeZone: .current, logger: logger,
            makeClient: makeClient, settings: settings, notify: notify,
            itemChanged: { item in await relay.itemChanged(item) },
            deletions: deletions, converter: converter, callAudio: callAudio,
            warmSummaryModel: { trigger in _ = warmer?.fire(trigger) })
        let model = MacTranscriptionModel(
            transcriber: MacTranscriber(environment: environment), deletions: deletions, isReady: isReady,
            onTokenRejected: onTokenRejected, askForNotifications: askForNotifications, warmer: warmer)
        relay.set(model)
        return model
    }

    /// The app's model: the real transport, Keychain token and preferences.
    static func live(app: AppModel) -> MacTranscriptionModel {
        let logger = AppLogger.app("transcription")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        do {
            // Also creates the Transcription folder that holds the deletion queue.
            try FileManager.default.createDirectory(
                at: MacTranscriptionLocation.uploadStaging(applicationSupport: support),
                withIntermediateDirectories: true)
        } catch {
            logger.error("transcription folder could not be created")
        }
        let relay = TranscriptionRelay()
        let transport = TokenRejectionWatch(wrapping: URLSessionTransport()) {
            await relay.tokenRejected()
        }
        // The warm call is not news for the user: a plain transport, never
        // TokenRejectionWatch, so a 401 to it does not open the token screen.
        let plain = URLSessionTransport()
        let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
            clock: SystemClock(), logger: AppLogger.app("summary-warm"),
            stampFile: MacTranscriptionLocation.summaryWarmStamp(applicationSupport: support),
            makeClient: {
                let endpoint = await MainActor.run { StoredConfiguration.endpoint(in: app.services.preferences) }
                guard let endpoint, let token = try? KeychainTokenStore().read() else { return nil }
                return EarmarkClient(endpoint: endpoint, token: token, transport: plain)
            }))
        return make(
            relay: relay, support: support,
            layout: { await MainActor.run { app.services.layout() } },
            makeClient: {
                let endpoint = await MainActor.run { StoredConfiguration.endpoint(in: app.services.preferences) }
                guard let endpoint, let token = try? KeychainTokenStore().read() else { return nil }
                return EarmarkClient(endpoint: endpoint, token: token, transport: transport)
            },
            settings: { await MainActor.run { StoredConfiguration.settings(in: app.services.preferences) } },
            notify: { notice in await MacNotifications.post(notice) },
            logger: logger, deletionLogger: AppLogger.app("deletion"),
            isReady: { [weak app] in app?.screen == .ready },
            onTokenRejected: { [weak app] in app?.tokenRejected() },
            askForNotifications: { await MacNotifications.askOnce() },
            converter: UploadAudioConverter(), callAudio: MacCallAudioReader(), warmer: warmer)
    }

    /// The user selected one meeting. When it has a transcript and no summary,
    /// asks earmark to load the summary model. Returns at once; nothing waits.
    func meetingOpened(key: String, layout: MeetingsLayout) {
        warmer?.meetingOpened { MacMeetingsLocation.folder(key: key, in: layout) }
    }

    /// Sets the recorder's two hooks.
    func connect(recorder: MacRecorderModel) {
        recorder.onDeliveryPassFinished = { [weak self] in self?.runPass() }
        recorder.onRecordingSaved = { [weak self] in self?.recordingSaved() }
    }

    /// Passes on activation and wake, and the timer that retries a wait for earmark.
    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            Task { @MainActor in self?.runPass() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.runPass() }
        })
        retryLoop?.cancel()
        let transcriber = self.transcriber
        retryLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(MacTranscriber.retryInterval))
                guard !Task.isCancelled else { return }
                if await transcriber.wantsRetryPass { self?.runPass() }
            }
        }
    }

    // MARK: Actions

    /// A pass over the meetings; does nothing until setup is done.
    func runPass() {
        guard isReady() else { return }
        let transcriber = self.transcriber
        Task { [weak self] in
            await transcriber.runPass()
            await self?.holdActivityWhileBusy()
        }
    }

    func retry(id: String) {
        let transcriber = self.transcriber
        Task { [weak self] in
            await transcriber.retry(id: id)
            await self?.holdActivityWhileBusy()
        }
    }

    /// A job was started from outside this model (the pending view's Transcribe):
    /// holds the activity while it runs.
    func noteWorkStarted() {
        Task { [weak self] in await self?.holdActivityWhileBusy() }
    }

    /// A recording was saved: ask once about notifications (the user just
    /// stopped a recording, so the reason is clear), then start its job.
    func recordingSaved() {
        let ask = askForNotifications
        Task { [weak self] in
            await ask()
            self?.runPass()
        }
    }

    // MARK: Rows

    func apply(_ item: MacTranscriptionItem) {
        if item.status == .notNeeded {
            items[item.id] = nil
        } else {
            let wasDone = items[item.id]?.status == .done
            items[item.id] = item
            if item.status == .done, !wasDone { onRowDone?(item.id) }
        }
    }

    func noteNotification(_ identifier: String) {
        recordedNotificationIDs.append(identifier)
    }

    // MARK: App Nap

    /// Holds a user-initiated activity while jobs run, so App Nap does not
    /// slow a menu-bar app that has no visible window.
    private func holdActivityWhileBusy() async {
        guard activity == nil else { return }
        let busy = await transcriber.hasWork
        guard busy, activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Sending recordings to earmark")
        let transcriber = self.transcriber
        Task { [weak self] in
            await transcriber.waitForIdle()
            await self?.endActivity()
        }
    }

    private func endActivity() async {
        if let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
        // Work that began between the last idle moment and now still needs the activity.
        await holdActivityWhileBusy()
    }
}
