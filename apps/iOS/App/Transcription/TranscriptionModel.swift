import EarshotCore
import Foundation
import Observation
import UserNotifications

/// What the transcript screen loads. Foundation types only, so the screen and
/// the simulator tests need no EarshotCore type.
enum TranscriptPageResult: Sendable, Equatable {
    case page(title: String, text: String)
    case unreadable

    static let unreadableText = "The transcript could not be read."
}

/// Holds the model and the app model weakly, for closures that must be Sendable.
private final class ModelRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: TranscriptionModel?

    func set(_ model: TranscriptionModel) { lock.withLock { self.model = model } }

    private func current() -> TranscriptionModel? { lock.withLock { model } }

    func tokenRejected() async {
        await MainActor.run {
            let model = self.current()
            model?.routeTokenRejection()
        }
    }

    func statusChanged(_ folderName: String, _ status: TranscriptionStatus) async {
        await MainActor.run {
            let model = self.current()
            model?.show(status, forFolder: folderName)
        }
    }
}

/// The background session, which exists only after the transcriber that
/// answers its events has been built.
private final class UploadsProxy: BackgroundUploading, @unchecked Sendable {
    private struct Unset: Error {}

    private let lock = NSLock()
    private var uploads: BackgroundUploads?

    func set(_ uploads: BackgroundUploads) { lock.withLock { self.uploads = uploads } }

    private var current: BackgroundUploads? { lock.withLock { uploads } }

    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) async throws -> UploadTicket {
        guard let uploads = current else { throw Unset() }
        return try uploads.start(upload, meeting: meeting, slot: slot, now: now)
    }

    func inFlightTickets() async -> [UploadTicket] {
        guard let uploads = current else { return [] }
        return await uploads.inFlightTickets()
    }

    func handleEvents(forSessionIdentifier identifier: String,
                      completionHandler: @escaping @Sendable () -> Void) -> Bool {
        guard let uploads = current else { return false }
        return uploads.handleEvents(forSessionIdentifier: identifier, completionHandler: completionHandler)
    }
}

private struct UploadProgressEvent: Sendable {
    let ticket: UploadTicket
    let sent: Int64
    let expected: Int64
}

/// The observable wiring around EarshotCore's PhoneTranscriber. Thin: every
/// decision is in EarshotCore.
@MainActor @Observable
final class TranscriptionModel {
    struct StatusRow: Equatable {
        let text: String
        let canRetry: Bool
        let isDone: Bool
    }

    /// Built on first use. Touching it creates the background session, so the
    /// events of an upload that finished while earshot was closed find a ready transcriber.
    static let shared: TranscriptionModel = TranscriptionModel.live()

    /// Folder name -> what the row shows.
    private(set) var statuses: [String: StatusRow] = [:]

    private let transcriber: PhoneTranscriber
    private let root: URL
    private let uploads: UploadsProxy
    @ObservationIgnored private weak var app: AppModel?

    private init(transcriber: PhoneTranscriber, root: URL, uploads: UploadsProxy) {
        self.transcriber = transcriber
        self.root = root
        self.uploads = uploads
    }

    // MARK: Wiring

    private static func live() -> TranscriptionModel {
        let logger = AppLogger.app("transcription")
        let support = URL.applicationSupportDirectory
        let root = PhoneMeetingsLocation.root(applicationSupport: support)
        let staging = PhoneMeetingsLocation.uploadStaging(applicationSupport: support)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try DeviceFileProtection.protectFolder(staging)
        } catch {
            logger.error("upload folder could not be protected")
        }

        let relay = ModelRelay()
        let proxy = UploadsProxy()
        let transport = TokenRejectionWatch(wrapping: URLSessionTransport()) {
            await relay.tokenRejected()
        }
        let environment = PhoneTranscriberEnvironment(
            root: root, stagingDirectory: staging, clock: SystemClock(), timeZone: .current,
            logger: logger, uploads: proxy,
            makeClient: { Self.makeClient(transport: transport) },
            settings: { Self.currentSettings() },
            notify: { notice in await Self.post(notice) },
            tokenRejected: { await relay.tokenRejected() },
            statusChanged: { folderName, status in await relay.statusChanged(folderName, status) })
        let transcriber = PhoneTranscriber(environment: environment)

        let (progress, continuation) = AsyncStream.makeStream(of: UploadProgressEvent.self)
        Task {
            for await event in progress {
                await transcriber.uploadProgress(event.ticket, sent: event.sent, expected: event.expected)
            }
        }
        let session = BackgroundUploads(
            stagingDirectory: staging,
            onProgress: { ticket, sent, expected in
                continuation.yield(UploadProgressEvent(ticket: ticket, sent: sent, expected: expected))
            },
            onCompletion: { ticket, result in
                await transcriber.uploadFinished(ticket, result: result)
            })
        proxy.set(session)

        let model = TranscriptionModel(transcriber: transcriber, root: root, uploads: proxy)
        relay.set(model)
        return model
    }

    /// nil when no server or no token is stored. Called from the transcriber's
    /// closures, never on the main actor, since the Keychain read blocks.
    private nonisolated static func makeClient(transport: any HTTPTransport) -> EarmarkClient? {
        guard let endpoint = StoredConfiguration.endpoint(in: UserDefaults.standard),
              let token = try? KeychainTokenStore().read() else { return nil }
        return EarmarkClient(endpoint: endpoint, token: token, transport: transport)
    }

    private nonisolated static func currentSettings() -> EarshotSettings {
        StoredConfiguration.settings(in: UserDefaults.standard)
    }

    /// Posts only when the user allowed notifications. Errors are ignored.
    private nonisolated static func post(_ notice: TranscriptReadyNotice) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = TranscriptReadyNotice.title
        content.body = TranscriptReadyNotice.body
        let request = UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    private nonisolated static func asksForNotificationPermission() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .notDetermined
    }

    // MARK: Called by the app

    /// Sets the weak app model and the recorder's hooks.
    func connect(app: AppModel, recorder: RecorderModel) {
        self.app = app
        recorder.onRecordingSaved = { [weak self] in self?.recordingSaved() }
        recorder.onRecordingsChanged = { [weak self] in self?.runPass() }
    }

    /// A pass over the meetings; does nothing until setup is done.
    func runPass() {
        guard app?.screen == .ready else { return }
        let transcriber = self.transcriber
        Task { await transcriber.runPass() }
    }

    func retry(folderName: String) {
        let transcriber = self.transcriber
        Task { await transcriber.retry(folderName: folderName) }
    }

    /// A recording was saved: start its upload, and ask once about notifications
    /// (the user just stopped a recording, so the reason is clear).
    func recordingSaved() {
        runPass()
        Task {
            guard await Self.asksForNotificationPermission() else { return }
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    /// The system relaunched earshot for a background session. Returns when the
    /// system's completion handler has been called, or at once for another session.
    func handleBackgroundEvents(identifier: String) async {
        let uploads = self.uploads
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let handled = uploads.handleEvents(forSessionIdentifier: identifier,
                                               completionHandler: { continuation.resume() })
            if !handled { continuation.resume() }
        }
    }

    /// Keeps the app running for a short grace time while work is left.
    func enteredBackground() {
        let box = BackgroundTaskBox()
        box.begin(name: "earshot transcription")
        let transcriber = self.transcriber
        Task {
            if await transcriber.hasWork { await transcriber.waitForIdle() }
            box.end()
        }
    }

    /// The transcript of a meeting, read off the main actor.
    func transcriptPage(folderName: String) async -> TranscriptPageResult {
        guard !folderName.isEmpty, !folderName.contains("/") else { return .unreadable }
        let root = self.root
        return await Task.detached { () -> TranscriptPageResult in
            let folder = MeetingFolder(url: root.appendingPathComponent(folderName, isDirectory: true))
            guard let document = try? folder.readTranscript() else { return .unreadable }
            let page = TranscriptPage(document: document, folderName: folderName)
            return .page(title: page.title, text: page.plainText)
        }.value
    }

    // MARK: Called by the transcriber's closures

    fileprivate func routeTokenRejection() {
        app?.tokenRejected()
    }

    fileprivate func show(_ status: TranscriptionStatus, forFolder folderName: String) {
        if status == .notNeeded {
            statuses[folderName] = nil
        } else {
            statuses[folderName] = StatusRow(text: status.text, canRetry: status.canRetry, isDone: status.isDone)
        }
    }
}
