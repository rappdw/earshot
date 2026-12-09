import EarshotCore
import Foundation
import Observation
import UserNotifications

/// Holds the model weakly, for closures that must be Sendable.
private final class LinkRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: LinkModel?

    func set(_ model: LinkModel) { lock.withLock { self.model = model } }

    private func current() -> LinkModel? { lock.withLock { model } }

    func tokenRejected() async {
        await MainActor.run {
            let model = self.current()
            model?.routeTokenRejection()
        }
    }

    func rowsChanged(_ rows: [LinkRow]) async {
        await MainActor.run {
            let model = self.current()
            model?.show(rows)
        }
    }

    func filesChanged(_ folderName: String) async {
        let recorder = await MainActor.run { self.current()?.recorder }
        await recorder?.meetingFilesChanged(folderName: folderName)
    }
}

/// The observable wiring around EarshotCore's LinkTranscriber. Thin: every
/// decision is in EarshotCore. Neither a link nor a title is ever logged.
@MainActor @Observable
final class LinkModel {
    /// One link in progress. Foundation types only.
    struct Row: Identifiable, Equatable {
        let id: String
        /// The link's host.
        let title: String
        let dateText: String
        /// Verbatim; earmark's own text for a failure.
        let statusText: String
        let isFailure: Bool
        let canRetry: Bool
    }

    enum AddResult: Equatable {
        case added
        case refused(String)
    }

    private(set) var rows: [Row] = []
    /// The Add Link sheet's text field.
    var draftText = ""

    let tracker: LinkTranscriber
    let root: URL
    /// False in tests, which have no app model: a pass then always runs.
    private let needsSetup: Bool
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored fileprivate weak var recorder: RecorderModel?

    init(tracker: LinkTranscriber, root: URL, needsSetup: Bool) {
        self.tracker = tracker
        self.root = root
        self.needsSetup = needsSetup
    }

    // MARK: Wiring

    static func live(transcriptions: TranscriptionModel) -> LinkModel {
        let logger = AppLogger.app("links")
        let root = PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory)
        let relay = LinkRelay()
        let transport = TokenRejectionWatch(wrapping: URLSessionTransport()) {
            await relay.tokenRejected()
        }
        let warmer = transcriptions.warmer
        let environment = LinkTranscriberEnvironment(
            root: root, clock: SystemClock(), timeZone: .current, policy: JobRunnerPolicy(), logger: logger,
            makeClient: { PhoneEarmarkAccess.makeClient(transport: transport) },
            settings: { PhoneEarmarkAccess.currentSettings() },
            notify: { notice in await Self.post(notice) },
            rowsChanged: { rows in await relay.rowsChanged(rows) },
            deletions: transcriptions.deletions,
            filesChanged: { folderName in await relay.filesChanged(folderName) },
            warmSummaryModel: { trigger in _ = warmer.fire(trigger) },
            protectFolder: { folder in try DeviceFileProtection.protectFolder(folder) },
            shareInbox: SharedContainer.inbox())
        let model = LinkModel(tracker: LinkTranscriber(environment: environment), root: root, needsSetup: true)
        relay.set(model)
        return model
    }

    /// Posts only when the user allowed notifications. Errors are ignored.
    private nonisolated static func post(_ notice: LinkReadyNotice) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = LinkReadyNotice.title
        content.body = LinkReadyNotice.body
        let request = UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// Sets the weak app and recorder models.
    func connect(app: AppModel, recorder: RecorderModel) {
        self.app = app
        self.recorder = recorder
    }

    // MARK: The Add Link sheet

    /// nil when the text may be added, and for an empty field; else the problem's message.
    func inputMessage(_ text: String) -> String? {
        switch LinkAddress.check(text) {
        case .success: return nil
        case .failure(.empty): return nil
        case .failure(let problem): return problem.message
        }
    }

    func canAdd(_ text: String) -> Bool {
        if case .success = LinkAddress.check(text) { return true }
        return false
    }

    /// Saves the link and sends it. Returns once the send is under way, not when earmark answers.
    func add(_ text: String) async -> AddResult {
        switch await tracker.add(text) {
        case .success: return .added
        case .failure(let refusal): return .refused(refusal.message)
        }
    }

    // MARK: Called by the app and the list

    /// A pass over the ledger; does nothing until setup is done.
    func runPass() {
        guard !needsSetup || app?.screen == .ready else { return }
        let tracker = self.tracker
        Task { await tracker.runPass() }
    }

    /// Publishes the share setup for the share extension (or removes it) from what the app shows:
    /// .ready -> true, the setup and folder screens -> false, loading or no app -> nil. Does
    /// nothing in tests (needsSetup false). The Keychain call runs off the main actor.
    func syncShareSetup() {
        guard needsSetup else { return }
        let ready: Bool?
        switch app?.screen {
        case .ready?: ready = true
        case .setup?, .chooseMeetingsFolder?: ready = false
        case .loading?, nil: ready = nil
        }
        Task.detached { ShareSetupPublisher.sync(ready: ready) }
    }

    func retry(id: String) {
        let tracker = self.tracker
        Task { await tracker.retry(id: id) }
    }

    func remove(id: String) async {
        _ = await tracker.remove(id: id)
    }

    /// Keeps the app running for a short grace time while a link is being followed.
    func enteredBackground() {
        let box = BackgroundTaskBox()
        box.begin(name: "earshot links")
        let tracker = self.tracker
        Task {
            if await tracker.hasWork { await tracker.waitForIdle() }
            box.end()
        }
    }

    // MARK: Called by the tracker's closures

    fileprivate func routeTokenRejection() {
        app?.tokenRejected()
    }

    func show(_ rows: [LinkRow]) {
        self.rows = rows.map { row in
            Row(id: row.id, title: row.title,
                dateText: row.addedAt.formatted(date: .abbreviated, time: .shortened),
                statusText: row.status.text, isFailure: row.status.isFailure, canRetry: row.status.canRetry)
        }
    }
}
