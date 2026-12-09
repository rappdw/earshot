import EarshotCore
import Foundation
import Observation

/// Holds the model weakly, for closures that must be Sendable.
private final class LibraryRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: LibraryModel?

    func set(_ model: LibraryModel) { lock.withLock { self.model = model } }

    private func current() -> LibraryModel? { lock.withLock { model } }

    func tokenRejected() async {
        await MainActor.run {
            let model = self.current()
            model?.routeTokenRejection()
        }
    }

    func statusChanged(_ folderName: String, _ status: SummaryStatus) async {
        await MainActor.run {
            let model = self.current()
            model?.show(status, forFolder: folderName)
        }
    }

    func notesWritten(_ folderName: String) async {
        await MainActor.run {
            let model = self.current()
            model?.noteWritten(forFolder: folderName)
        }
    }
}

/// The observable wiring around EarshotCore's PhoneSummarizer, the deletion
/// queue, rename, delete and search. Thin: every decision is in EarshotCore.
@MainActor @Observable
final class LibraryModel {
    enum EditResult: Equatable {
        case done
        case refused(String)
    }

    enum NotesResult: Equatable {
        case none
        case text(String)
        case unreadable
    }

    struct SearchRow: Identifiable, Equatable {
        let id: String
        let folderName: String
        let title: String
        let dateText: String
        let snippet: String
        let countText: String
        let hasTranscript: Bool
        /// A link item: its title is shown on one line.
        let isLink: Bool
    }

    static let unreadableNotesText = "The summary could not be read."

    var searchText = ""
    private(set) var searchRows: [SearchRow] = []
    private(set) var searchSummary = ""
    /// Bumped each time notes.md is written, so an open Summary tab reloads.
    private(set) var notesRevision: [String: Int] = [:]

    /// Folder name -> the summary status the screens show.
    private var statuses: [String: SummaryStatus] = [:]

    @ObservationIgnored private let summarizer: PhoneSummarizer
    @ObservationIgnored let deletions: EarmarkDeletionQueue
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let transcriptions: TranscriptionModel?
    /// Delete Recording runs on this actor, so it never overlaps a sweep or a share.
    @ObservationIgnored private let retention: PhoneAudioRetention
    @ObservationIgnored private let clientProvider: @Sendable () -> EarmarkClient?
    /// Asks earmark to load the summary model when a meeting is opened (step 24q); nil in tests that have none.
    @ObservationIgnored let warmer: SummaryWarmer?
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private weak var recorder: RecorderModel?

    init(summarizer: PhoneSummarizer, deletions: EarmarkDeletionQueue, root: URL, timeZone: TimeZone,
         transcriptions: TranscriptionModel?, retention: PhoneAudioRetention,
         clientProvider: @escaping @Sendable () -> EarmarkClient?, warmer: SummaryWarmer? = nil) {
        self.warmer = warmer
        self.summarizer = summarizer
        self.retention = retention
        self.deletions = deletions
        self.root = root
        self.timeZone = timeZone
        self.transcriptions = transcriptions
        self.clientProvider = clientProvider
    }

    // MARK: Wiring

    static func live(transcriptions: TranscriptionModel, retention: PhoneAudioRetention) -> LibraryModel {
        let logger = AppLogger.app("library")
        let root = PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory)
        let relay = LibraryRelay()
        let transport = TokenRejectionWatch(wrapping: URLSessionTransport()) {
            await relay.tokenRejected()
        }
        let environment = PhoneSummarizerEnvironment(
            root: root, clock: SystemClock(), timeZone: .current, logger: logger,
            makeClient: { PhoneEarmarkAccess.makeClient(transport: transport) },
            statusChanged: { folderName, status in await relay.statusChanged(folderName, status) },
            notesWritten: { folderName in await relay.notesWritten(folderName) })
        let model = LibraryModel(
            summarizer: PhoneSummarizer(environment: environment), deletions: transcriptions.deletions,
            root: root, timeZone: .current, transcriptions: transcriptions, retention: retention,
            clientProvider: { PhoneEarmarkAccess.makeClient(transport: transport) },
            warmer: transcriptions.warmer)
        relay.set(model)
        return model
    }

    /// Sets the weak app and recorder models.
    func connect(app: AppModel, recorder: RecorderModel) {
        self.app = app
        self.recorder = recorder
    }

    // MARK: Passes

    /// A pass over the summaries and the deletion queue; does nothing until setup is done.
    func runPass() {
        guard app?.screen == .ready else { return }
        let summarizer = self.summarizer
        let root = self.root
        Task {
            await Task.detached { MeetingDeletion.sweepLeftovers(in: root) }.value
            await summarizer.runPass()
            await drainDeletions()
        }
    }

    /// Keeps the app running for a short grace time while a summary is running.
    func enteredBackground() {
        let box = BackgroundTaskBox()
        box.begin(name: "earshot summary")
        let summarizer = self.summarizer
        Task {
            if await summarizer.hasWork { await summarizer.waitForIdle() }
            box.end()
        }
    }

    /// One DELETE per queued earmark job. The client is built off the main
    /// actor, since the Keychain read blocks.
    private func drainDeletions() async {
        let provider = self.clientProvider
        let deletions = self.deletions
        let client = await Task.detached { provider() }.value
        if let client { _ = await deletions.drain(using: client) }
    }

    // MARK: Summaries

    /// The user opened a meeting. When it has a transcript and no summary,
    /// asks earmark to load the summary model. Returns at once; nothing waits.
    func meetingOpened(folderName: String) {
        let root = self.root
        warmer?.meetingOpened { PhoneMeetingsLocation.folder(named: folderName, in: root) }
    }

    func summarize(folderName: String) {
        let summarizer = self.summarizer
        Task { await summarizer.summarize(folderName: folderName) }
    }

    func summaryRowText(folderName: String, hasNotes: Bool) -> String {
        (statuses[folderName] ?? SummaryStatus.none).rowText(hasNotes: hasNotes)
    }

    func summaryRowIsFailure(folderName: String) -> Bool {
        statuses[folderName]?.isFailure ?? false
    }

    func summaryPanel(folderName: String, hasNotes: Bool) -> SummaryPanel {
        SummaryPanel(status: statuses[folderName] ?? SummaryStatus.none, hasNotes: hasNotes)
    }

    /// The meeting's notes, read off the main actor.
    func notesText(folderName: String) async -> NotesResult {
        let root = self.root
        return await Task.detached { () -> NotesResult in
            guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else { return .none }
            do {
                guard let text = try folder.readNotes() else { return .none }
                return .text(text)
            } catch {
                return .unreadable
            }
        }.value
    }

    /// The link a link item was made from (meeting.json source_url); nil for a recorded meeting
    /// and when the folder is gone. Read off the main actor.
    func linkSource(folderName: String) async -> String? {
        let root = self.root
        return await Task.detached { () -> String? in
            PhoneMeetingsLocation.folder(named: folderName, in: root)?.linkSource()
        }.value
    }

    // MARK: Rename and delete

    func canRename(_ text: String) -> Bool {
        MeetingRename.validated(text) != nil
    }

    func rename(folderName: String, to title: String) async -> EditResult {
        let root = self.root
        let result = await Task.detached { () -> EditResult in
            guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else {
                return .refused(MeetingEditError.notFound.message)
            }
            do {
                try MeetingRename.rename(folder, to: title)
                return .done
            } catch let error as MeetingEditError {
                return .refused(error.message)
            } catch {
                return .refused(MeetingEditError.couldNotSave.message)
            }
        }.value
        if result == .done {
            await recorder?.refreshList()
            if isSearching { await search() }
        }
        return result
    }

    /// Delete Recording: removes the meeting's audio and keeps everything else.
    /// A refusal comes back as its message.
    func deleteRecording(folderName: String) async -> EditResult {
        let inFlight = transcriptions?.statuses[folderName]?.isInFlight ?? false
        let result: EditResult
        do {
            _ = try await retention.removeAudio(folderName: folderName, transcriptionInFlight: inFlight)
            result = .done
        } catch let error as AudioRemovalError {
            result = .refused(error.message(for: .iPhone))
        } catch {
            result = .refused(AudioRemovalError.couldNotRemove.message(for: .iPhone))
        }
        // Some files may be gone even after couldNotRemove.
        if result == .done || result == .refused(AudioRemovalError.couldNotRemove.message(for: .iPhone)) {
            await recorder?.refreshList()
            if isSearching { await search() }
        }
        return result
    }

    func delete(folderName: String) async -> EditResult {
        guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else {
            return .refused(MeetingEditError.notFound.message)
        }
        if let refusal = MeetingDeletion.refusal(for: folder) { return .refused(refusal.message) }
        await transcriptions?.forget(folderName: folderName)
        await summarizer.forget(folderName: folderName)
        let deletions = self.deletions
        let result = await Task.detached { () -> EditResult in
            do {
                _ = try await MeetingDeletion.delete(folder, queue: deletions)
                return .done
            } catch let error as MeetingEditError {
                return .refused(error.message)
            } catch {
                return .refused(MeetingEditError.couldNotDelete.message)
            }
        }.value
        guard result == .done else { return result }
        await recorder?.refreshList()
        if isSearching { await search() }
        Task { await drainDeletions() }
        return .done
    }

    // MARK: Search

    /// True while the search field holds a query.
    var isSearching: Bool { SearchQuery(searchText) != nil }

    /// Searches `searchText`, after a short pause that the next keystroke cancels.
    func search() async {
        let text = searchText
        guard SearchQuery(text) != nil else {
            searchRows = []
            searchSummary = ""
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        if Task.isCancelled { return }
        let root = self.root
        let zone = self.timeZone
        let task = Task.detached { () -> LibrarySearchResults? in
            try? MeetingSearchRows.search(text, root: root, timeZone: zone, isCancelled: { Task.isCancelled })
        }
        let results = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled { return }
        guard let results else {
            searchRows = []
            searchSummary = ""
            return
        }
        searchRows = MeetingSearchRows.rows(from: results).map { row in
            SearchRow(id: row.id, folderName: row.folderName, title: row.title,
                      dateText: row.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "",
                      snippet: row.snippet, countText: row.matchCountText, hasTranscript: row.hasTranscript,
                      isLink: row.isLink)
        }
        searchSummary = MeetingSearchRows.summaryText(results)
    }

    // MARK: Called by the summarizer's closures

    fileprivate func routeTokenRejection() {
        app?.tokenRejected()
    }

    fileprivate func show(_ status: SummaryStatus, forFolder folderName: String) {
        if status == .none {
            statuses[folderName] = nil
        } else {
            statuses[folderName] = status
        }
    }

    fileprivate func noteWritten(forFolder folderName: String) {
        notesRevision[folderName, default: 0] += 1
    }
}
