import AppKit
import EarshotCore
import Foundation
import Observation

/// Holds the model weakly, for closures that must be Sendable.
final class LibraryRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var model: MacLibraryModel?

    func set(_ model: MacLibraryModel) { lock.withLock { self.model = model } }

    private func current() -> MacLibraryModel? { lock.withLock { model } }

    func tokenRejected() async {
        await MainActor.run {
            let model = self.current()
            model?.onTokenRejected()
        }
    }

    func statusChanged(_ key: String, _ status: SummaryStatus) async {
        await MainActor.run {
            let model = self.current()
            model?.show(status, forKey: key)
        }
    }

    func notesWritten(_ key: String) async {
        await MainActor.run {
            let model = self.current()
            model?.noteWritten(forKey: key)
        }
    }

    func events(_ events: [LibraryEvent]) async {
        await MainActor.run {
            let model = self.current()
            model?.handle(events)
        }
    }
}

/// The observable wiring around EarshotCore's library types: the scan, the
/// sections and rows, the open meeting, search, summaries, rename, delete and
/// the folder watcher. Thin: every decision is in EarshotCore.
@MainActor @Observable
final class MacLibraryModel {
    struct SidebarEntry: Identifiable, Equatable {
        /// The section's raw value.
        let id: String
        let title: String
        let count: Int
    }

    /// A row as the views read it. Foundation types only.
    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let contextName: String?
        let dateText: String
        let durationText: String
        let statusText: String
        let isFailure: Bool
        let hasTranscript: Bool
        let hasNotes: Bool
        /// Delete Recording is offered (DESIGN 4.14).
        let canDeleteRecording: Bool
        /// Transcribe Again is offered (DESIGN 4.16).
        var canTranscribeAgain = false
        /// The meeting waits to be transcribed again.
        var isTranscribingAgain = false
        /// Summarize is possible: a transcript, and no Transcribe Again waiting.
        var canSummarize = true
    }

    struct SearchRow: Identifiable, Equatable {
        /// The meeting's key.
        let id: String
        let title: String
        let contextName: String?
        let dateText: String
        let snippet: String
        let countText: String
    }

    /// The open meeting. Foundation types only.
    struct Detail: Equatable {
        let key: String
        let title: String
        let contextName: String?
        let dateText: String
        let durationText: String
        let transcriptText: String
        let notesText: String
        let hasTranscript: Bool
        let hasNotes: Bool
        let notices: [String]
        /// The local audio files the player opens, far channel first.
        let playbackFiles: [URL]
        /// Where each transcript line's timestamp is in `transcriptText`.
        let seekMap: TranscriptSeekMap
        /// Transcribe Again is offered or waiting (DESIGN 4.16).
        let transcribeAgain: MacTranscribeAgainState
        /// notes.md is still the summary of the transcript Transcribe Again replaced.
        let summaryIsFromEarlierTranscript: Bool
        /// The link of a link item (DESIGN 4.17); nil for every other meeting.
        let sourceText: String?
    }

    /// One entry of the Move to submenu. Foundation types only.
    struct MoveChoice: Identifiable, Equatable {
        /// "business", "personal" or "root".
        let id: String
        let title: String
        let isEnabled: Bool
    }

    /// The transcription line of the open meeting, when there is one to show.
    struct TranscriptionLine: Equatable {
        let text: String
        let isFailure: Bool
        let canRetry: Bool
    }

    static let goneText = "This meeting is no longer in the meetings folder."
    /// "Move to"
    static let moveMenuTitle = MeetingMoveMenu.title
    /// The sidebar's Pending item. Not a MacLibrarySection: the pending view has its own list.
    static let pendingSectionID = "pending"

    private(set) var sidebar: [SidebarEntry] = []
    /// The selected section's raw value.
    private(set) var section = MacLibrarySection.all.rawValue
    /// One line per context whose current folder cannot be reached, from the last scan.
    private(set) var folderNotices: [String] = []
    var searchText = ""
    private(set) var searchRows: [SearchRow] = []
    private(set) var searchSummary = ""
    private(set) var selection: String?
    /// Every selected row of the list. One key matches `selection`; several leave `selection` nil.
    private(set) var selectedKeys: Set<String> = []
    private(set) var detail: Detail?
    /// Shown instead of the detail after the open meeting left the folder.
    private(set) var goneNotice: String?
    /// The last refusal or failure, shown in an alert.
    var message: String?

    private var libraryRows: [MacLibraryRow] = []
    /// Which meetings offer or wait for Transcribe Again, from the last scan.
    @ObservationIgnored private var survey = MacTranscribeAgainSurvey.empty
    @ObservationIgnored private var scan: LibraryScan?
    /// Called with each successful scan, after the rows are rebuilt.
    @ObservationIgnored var onScan: (@MainActor (LibraryScan) -> Void)?
    /// True while an import is writing (the window's importer); a move waits for it.
    @ObservationIgnored var isImporting: @MainActor () -> Bool = { false }
    /// True while the recorder runs a delivery pass; set by the app delegate. An
    /// earlier folder is not dropped meanwhile.
    @ObservationIgnored var isDelivering: @MainActor () -> Bool = { false }
    /// Counts the selections the user made, so a move can tell if the user chose again meanwhile.
    @ObservationIgnored private var userSelectionChanges = 0
    /// Meetings a move, delete, Delete Recording or rename of this window is changing now.
    @ObservationIgnored private var busyKeys: Set<String> = []
    /// True while moveEarlierMeetings runs. One run at a time, app-wide.
    @ObservationIgnored private(set) var isMovingEarlierMeetings = false
    private var statuses: [String: SummaryStatus] = [:]

    @ObservationIgnored let transcription: MacTranscriptionModel
    @ObservationIgnored let summarizer: PhoneSummarizer
    @ObservationIgnored private let support: URL
    @ObservationIgnored private let timeZone: TimeZone
    /// The layout as last resolved (actions).
    @ObservationIgnored private let layoutProvider: @MainActor () -> MeetingsLayout?
    /// The layout with the context folders resolved again (each scan).
    @ObservationIgnored private let scanLayoutProvider: @MainActor () -> MeetingsLayout?
    @ObservationIgnored private let usableRootProvider: @MainActor () -> URL?
    @ObservationIgnored private let pruneEarlier: @MainActor (Set<String>) -> Bool
    @ObservationIgnored private let isReady: @MainActor () -> Bool
    @ObservationIgnored private let folderLost: @MainActor () -> Void
    @ObservationIgnored let onTokenRejected: @MainActor () -> Void
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let watches: Bool
    @ObservationIgnored private let logger = AppLogger.app("library")
    @ObservationIgnored private let relay: LibraryRelay

    @ObservationIgnored private var started = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var detailGeneration = 0
    @ObservationIgnored private var watcher: FolderWatcher?
    /// The folders the watcher covers, sorted, as FSEvents names them.
    @ObservationIgnored private var watchedPaths: [String] = []
    /// The layout the watcher's paths came from, for reading its events.
    @ObservationIgnored private var watchedLayout: MeetingsLayout?
    @ObservationIgnored private var needsNewWatcher = false
    @ObservationIgnored private var loops: [Task<Void, Never>] = []

    init(transcription: MacTranscriptionModel, summarizer: PhoneSummarizer, relay: LibraryRelay,
         support: URL, timeZone: TimeZone, watches: Bool, pasteboard: NSPasteboard,
         layout: @escaping @MainActor () -> MeetingsLayout?,
         scanLayout: @escaping @MainActor () -> MeetingsLayout?,
         usableRoot: @escaping @MainActor () -> URL?,
         pruneEarlier: @escaping @MainActor (Set<String>) -> Bool,
         isReady: @escaping @MainActor () -> Bool, folderLost: @escaping @MainActor () -> Void,
         onTokenRejected: @escaping @MainActor () -> Void) {
        self.transcription = transcription
        self.summarizer = summarizer
        self.relay = relay
        self.support = support
        self.timeZone = timeZone
        self.watches = watches
        self.pasteboard = pasteboard
        self.layoutProvider = layout
        self.scanLayoutProvider = scanLayout
        self.usableRootProvider = usableRoot
        self.pruneEarlier = pruneEarlier
        self.isReady = isReady
        self.folderLost = folderLost
        self.onTokenRejected = onTokenRejected
    }

    // MARK: Wiring

    /// The app's model: the real transport, Keychain token, folder access and pasteboard.
    static func live(app: AppModel, transcription: MacTranscriptionModel) -> MacLibraryModel {
        let logger = AppLogger.app("library")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let relay = LibraryRelay()
        let transport = TokenRejectionWatch(wrapping: URLSessionTransport()) {
            await relay.tokenRejected()
        }
        let summarizer = makeSummarizer(
            relay: relay, logger: logger,
            layout: { await MainActor.run { app.services.layout() } },
            makeClient: {
                let endpoint = await MainActor.run { StoredConfiguration.endpoint(in: app.services.preferences) }
                guard let endpoint, let token = try? KeychainTokenStore().read() else { return nil }
                return EarmarkClient(endpoint: endpoint, token: token, transport: transport)
            })
        let model = MacLibraryModel(
            transcription: transcription, summarizer: summarizer, relay: relay, support: support,
            timeZone: .current, watches: true, pasteboard: NSPasteboard.general,
            layout: { [weak app] in app?.services.layout() },
            scanLayout: { [weak app] in app?.services.contextLayout() },
            usableRoot: { [weak app] in app?.services.meetingsFolder.usableRoot() },
            pruneEarlier: { [weak app] ids in app?.services.contextFolders.prune(emptyEarlierIDs: ids) ?? false },
            isReady: { [weak app] in app?.screen == .ready },
            folderLost: { [weak app] in app?.meetingsFolderLost() },
            onTokenRejected: { [weak app] in app?.tokenRejected() })
        relay.set(model)
        return model
    }

    /// One summarizer over the Mac's meetings, by key.
    static func makeSummarizer(
        relay: LibraryRelay, logger: AppLogger,
        layout: @escaping @Sendable () async -> MeetingsLayout?,
        makeClient: @escaping @Sendable () async -> EarmarkClient?
    ) -> PhoneSummarizer {
        PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(layout: layout), passResumesOnlyAppJobs: true, clock: SystemClock(), timeZone: .current,
            logger: logger, makeClient: makeClient,
            statusChanged: { key, status in await relay.statusChanged(key, status) },
            notesWritten: { key in await relay.notesWritten(key) }))
    }

    /// Chains the library's refresh after the recorder's delivery pass hook.
    func connect(recorder: MacRecorderModel) {
        let previous = recorder.onDeliveryPassFinished
        recorder.onDeliveryPassFinished = { [weak self] in
            previous?()
            self?.refresh()
            // A summary held on a rejected token resumes once a new token is saved.
            self?.runSummaryPass()
        }
    }

    /// Observers, the first scan and the first summary pass. Safe to call
    /// again: the observers are made once; the scan and the pass run each time.
    func start() {
        if !started {
            started = true
            installObservers()
            transcription.onRowDone = { [weak self] _ in self?.refresh() }
        }
        refresh()
        runSummaryPass()
    }

    private func installObservers() {
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                self?.runSummaryPass()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.runSummaryPass() }
        })
        // A disk that was ejected or connected may hold a chosen folder. The
        // watcher alone may not report it, so look again. The notification's details are not read.
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.volumesChanged() }
            })
        }
        // A summary that waits for an unreachable earmark is tried again every 300 seconds.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { return }
                self?.retrySummariesIfWaiting()
            }
        })
        // Without a watcher the list is rescanned every 60 seconds.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                self?.pollIfNotWatching()
            }
        })
    }

    private func volumesChanged() {
        needsNewWatcher = true
        refresh()
    }

    private func retrySummariesIfWaiting() {
        if statuses.values.contains(where: { $0 == .waitingForEarmark(.unreachable) }) { runSummaryPass() }
    }

    private func pollIfNotWatching() {
        if watches, watcher == nil { refresh() }
    }

    // MARK: Rows

    /// The rows of the selected section, with the status lines now.
    var rows: [Row] {
        libraryRows.map { row in
            let transcriptionStatus = transcription.row(id: row.id)?.status
            let summary = statuses[row.id] ?? SummaryStatus.none
            return Row(id: row.id, title: row.title, contextName: row.context?.rawValue.capitalized,
                       dateText: Self.dateText(row.startedAt), durationText: row.durationText,
                       statusText: row.statusText(transcription: transcriptionStatus, summary: summary),
                       isFailure: row.statusIsFailure(transcription: transcriptionStatus, summary: summary),
                       hasTranscript: row.hasTranscript, hasNotes: row.hasNotes,
                       canDeleteRecording: row.offersDeleteRecording(
                           transcriptionInFlight: transcriptionStatus?.isInFlight ?? false),
                       canTranscribeAgain: row.canTranscribeAgain, isTranscribingAgain: row.isTranscribingAgain,
                       canSummarize: row.canSummarize)
        }
    }

    var isSearching: Bool { SearchQuery(searchText) != nil }

    /// The layout as last resolved; nil when there is no meetings folder.
    var currentLayout: MeetingsLayout? { layoutProvider() }

    /// A folder was chosen or removed: rebuild the watcher at the next scan, and rescan.
    func contextFoldersChanged() {
        needsNewWatcher = true
        refresh()
    }

    func selectSection(_ raw: String) {
        guard MacLibrarySection(rawValue: raw) != nil || raw == Self.pendingSectionID else { return }
        section = raw
        rebuildRows()
    }

    private func rebuildRows() {
        guard let scan else {
            libraryRows = []
            return
        }
        libraryRows = MacLibraryRow.rows(from: scan, section: MacLibrarySection(rawValue: section) ?? .all,
                                         survey: survey)
    }

    private static func dateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? ""
    }

    private static func contextName(_ context: MeetingContext?) -> String? {
        context?.rawValue.capitalized
    }

    // MARK: Refresh

    /// A coalesced rescan: when one runs, one more is queued.
    func refresh() {
        guard isReady() else { return }
        if refreshTask != nil {
            refreshAgain = true
            return
        }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.runRefreshes()
            self.refreshTask = nil
        }
    }

    private func runRefreshes() async {
        repeat {
            refreshAgain = false
            await scanOnce()
        } while refreshAgain
    }

    private func scanOnce() async {
        guard let layout = scanLayoutProvider() else {
            scan = nil
            libraryRows = []
            sidebar = []
            folderNotices = []
            stopWatcher()
            return
        }
        let zone = timeZone
        let scanned = await Task.detached { () -> (scan: LibraryScan, survey: MacTranscribeAgainSurvey)? in
            MacMeetingsLocation.sweepDeletionLeftovers(in: layout)
            guard let found = try? MeetingLibrary(layout: layout, timeZone: zone)
                .scan(isCancelled: { Task.isCancelled }) else { return nil }
            return (found, MacTranscribeAgainSurvey.make(from: found))
        }.value
        // A scan error leaves the rows as they were.
        guard let scanned else { return }
        let result = scanned.scan
        survey = scanned.survey
        scan = result
        logger.info("library scan found \(result.entries.count) meetings")
        sidebar = MacLibrarySidebarItem.items(for: result).map {
            SidebarEntry(id: $0.section.rawValue, title: $0.section.title, count: $0.count)
        }
        if section != Self.pendingSectionID, !sidebar.contains(where: { $0.id == section }) {
            section = MacLibrarySection.all.rawValue
        }
        rebuildRows()
        folderNotices = ContextFolderNotice.libraryLines(layout: layout)
        onScan?(result)
        if let key = selection {
            if result.entries.contains(where: { MacMeetingsLocation.key(for: $0) == key }) {
                reloadDetail()
            } else {
                dropSelection(gone: true)
            }
        } else if selectedKeys.count > 1 {
            let present = Set(result.entries.map { MacMeetingsLocation.key(for: $0) })
            let kept = selectedKeys.intersection(present)
            if kept != selectedKeys { setSelection(many: kept) }
        }
        dropEmptyEarlierFolders(of: layout, scan: result)
        startWatcherIfNeeded(layout: layout)
    }

    /// An earlier folder that was reachable and listed with no meetings is
    /// forgotten, unless a change of this window or the recorder is running. No
    /// file is touched. One more scan follows, so the watcher lets go of it.
    private func dropEmptyEarlierFolders(of layout: MeetingsLayout, scan result: LibraryScan) {
        let empty = layout.emptyEarlierIDs(in: result)
        guard !empty.isEmpty, layout == layoutProvider(), busyKeys.isEmpty, !isImporting(), !isDelivering()
        else { return }
        if pruneEarlier(empty) { refresh() }
    }

    /// Rescans, waits for the scan to end, then shows All meetings with `key` selected.
    func reveal(key: String) async {
        refresh()
        while let task = refreshTask { await task.value }
        selectSection(MacLibrarySection.all.rawValue)
        select(key)
    }

    private func dropSelection(gone: Bool) {
        if let key = selection { selectedKeys.remove(key) }
        if !gone { selectedKeys = [] }
        selection = nil
        detail = nil
        detailTask?.cancel()
        detailGeneration += 1
        goneNotice = gone ? Self.goneText : nil
    }

    // MARK: Watcher

    private func startWatcherIfNeeded(layout: MeetingsLayout) {
        guard watches else { return }
        // The meetings folder and every reachable chosen folder, current or earlier.
        let mapped = layout.mappingFolders {
            URL(fileURLWithPath: FolderWatcher.resolvedPath($0.path), isDirectory: true)
        }
        var found: Set<String> = [mapped.meetingsFolder.path]
        for location in mapped.locations where location.locationKey?.contains("@") == true {
            found.insert(location.url.path)
        }
        let paths = found.sorted()
        watchedLayout = mapped
        if watcher != nil, watchedPaths == paths, !needsNewWatcher { return }
        stopWatcher()
        watchedLayout = mapped
        needsNewWatcher = false
        let relay = self.relay
        let made = FolderWatcher(paths: paths) { raw in
            let events = raw.map { event -> LibraryEvent in
                var flags: LibraryEventFlags = []
                if event.mustScanSubDirs { flags.insert(.mustScanSubDirs) }
                if event.dropped { flags.insert(.eventsDropped) }
                if event.rootChanged { flags.insert(.rootChanged) }
                return LibraryEvent(path: event.path, flags: flags)
            }
            Task { await relay.events(events) }
        }
        if let made {
            watcher = made
            watchedPaths = paths
        } else {
            logger.error("folder watcher could not start")
        }
    }

    private func stopWatcher() {
        watcher?.stop()
        watcher = nil
        watchedPaths = []
        watchedLayout = nil
    }

    /// What the watcher reported. Called on the main actor.
    func handle(_ events: [LibraryEvent]) {
        guard let watchedLayout else { return }
        let changes = LibraryChanges.from(events, locations: watchedLayout.locations)
        if changes.isEmpty { return }
        if changes.rootChanged {
            guard usableRootProvider() != nil else {
                stopWatcher()
                folderLost()
                return
            }
            needsNewWatcher = true
            refresh()
            return
        }
        if changes.listChanged || changes.everything { refresh() }
        if let key = selection, changes.affects(key: key) { reloadDetail() }
    }

    // MARK: Selection and detail

    func select(_ key: String?) {
        userSelectionChanges += 1
        setSelection(key)
        warmForOpened(key)
    }

    /// The list's multi-selection. One key: select(key). None: select(nil).
    /// Several: no open meeting, and the keys are held in `selectedKeys`.
    func selectMany(_ keys: Set<String>) {
        userSelectionChanges += 1
        setSelection(many: keys)
        if keys.count == 1 { warmForOpened(keys.first) }
    }

    /// The user's selection opened a meeting: warm the summary model if it has
    /// a transcript and no summary. Not called for file-change reloads.
    private func warmForOpened(_ key: String?) {
        if let key, let layout = layoutProvider() { transcription.meetingOpened(key: key, layout: layout) }
    }

    private func setSelection(_ key: String?) {
        goneNotice = nil
        guard let key else {
            dropSelection(gone: false)
            return
        }
        selection = key
        selectedKeys = [key]
        reloadDetail()
    }

    private func setSelection(many keys: Set<String>) {
        switch keys.count {
        case 0:
            setSelection(nil)
        case 1:
            setSelection(keys.first)
        default:
            selection = nil
            detail = nil
            detailTask?.cancel()
            detailGeneration += 1
            goneNotice = nil
            selectedKeys = keys
        }
    }

    /// "2 meetings selected." when several rows are selected, else nil.
    var selectionCountText: String? {
        selectedKeys.count >= 2 ? MeetingMoveMenu.selectionText(count: selectedKeys.count) : nil
    }

    private func reloadDetail() {
        guard let key = selection, let layout = layoutProvider() else {
            detail = nil
            return
        }
        detailGeneration += 1
        let generation = detailGeneration
        detailTask?.cancel()
        let zone = timeZone
        detailTask = Task { [weak self] in
            let loaded = await Task.detached { () -> MacMeetingDetail? in
                MacMeetingDetail.load(key: key, layout: layout, timeZone: zone)
            }.value
            guard let self, generation == self.detailGeneration else { return }
            self.apply(loaded, forKey: key)
        }
    }

    private func apply(_ loaded: MacMeetingDetail?, forKey key: String) {
        guard selection == key else { return }
        guard let loaded else {
            dropSelection(gone: true)
            return
        }
        detail = Detail(
            key: key, title: loaded.title, contextName: Self.contextName(loaded.context),
            dateText: Self.dateText(loaded.startedAt), durationText: loaded.durationText,
            transcriptText: loaded.transcript.displayText, notesText: loaded.notes.displayText,
            hasTranscript: loaded.transcript.hasTranscript, hasNotes: loaded.notes.hasNotes,
            notices: loaded.notices, playbackFiles: loaded.playbackFiles, seekMap: loaded.transcript.seekMap,
            transcribeAgain: loaded.transcribeAgain,
            summaryIsFromEarlierTranscript: loaded.summaryIsFromEarlierTranscript,
            sourceText: loaded.sourceURL)
    }

    /// The playback time of the timestamp at a UTF-16 index of the open
    /// meeting's transcript text; nil when the index is not inside a timestamp.
    func seekSeconds(atTranscriptIndex index: Int) -> Double? {
        detail?.seekMap.seconds(atUTF16Offset: index)
    }

    // MARK: Search

    /// Searches `searchText` over every meeting, after a short pause that the next keystroke cancels.
    func search() async {
        let text = searchText
        guard SearchQuery(text) != nil, let layout = layoutProvider() else {
            searchRows = []
            searchSummary = ""
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        if Task.isCancelled { return }
        let zone = timeZone
        let task = Task.detached { () -> LibrarySearchResults? in
            try? MeetingSearchRows.search(text, layout: layout, timeZone: zone, isCancelled: { Task.isCancelled })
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
            SearchRow(id: row.key, title: row.title, contextName: Self.contextName(row.context),
                      dateText: Self.dateText(row.startedAt), snippet: row.snippet, countText: row.matchCountText)
        }
        searchSummary = MeetingSearchRows.summaryText(results)
    }

    // MARK: Summaries

    /// A pass over the saved summary jobs; does nothing until setup is done.
    func runSummaryPass() {
        guard isReady() else { return }
        let summarizer = self.summarizer
        Task { await summarizer.runPass() }
    }

    @discardableResult
    func summarize(key: String) -> Task<Void, Never> {
        let summarizer = self.summarizer
        return Task { await summarizer.summarize(folderName: key) }
    }

    func summaryPanel(key: String, hasNotes: Bool) -> SummaryPanel {
        SummaryPanel(status: statuses[key] ?? SummaryStatus.none, hasNotes: hasNotes, platform: .mac)
    }

    /// Summarize is offered when the meeting has a transcript and no summary is working.
    func canSummarize(_ detail: Detail) -> Bool {
        detail.hasTranscript && detail.transcribeAgain.allowsSummarize
            && summaryPanel(key: detail.key, hasNotes: detail.hasNotes).showsSummarize
    }

    /// The meeting waits to be transcribed again, by the last scan or the open meeting.
    private func isTranscribingAgain(key: String) -> Bool {
        if let row = libraryRows.first(where: { $0.id == key }) { return row.isTranscribingAgain }
        return detail?.key == key && detail?.transcribeAgain == .requested
    }

    func transcriptionLine(key: String) -> TranscriptionLine? {
        let shown = MacTranscribeAgain.displayedStatus(transcription.row(id: key)?.status,
                                                       isRequested: isTranscribingAgain(key: key))
        guard let status = shown else { return nil }
        switch status {
        case .notNeeded, .done: return nil
        default:
            return TranscriptionLine(text: status.text(for: .mac), isFailure: status.canRetry,
                                     canRetry: status.canRetry)
        }
    }

    func retryTranscription(key: String) {
        transcription.retry(id: key)
    }

    fileprivate func show(_ status: SummaryStatus, forKey key: String) {
        if status == .none {
            statuses[key] = nil
        } else {
            statuses[key] = status
        }
    }

    fileprivate func noteWritten(forKey key: String) {
        refresh()
        if selection == key { reloadDetail() }
    }

    // MARK: Rename and delete

    func canRename(_ text: String) -> Bool {
        MeetingRename.validated(text) != nil
    }

    private func makeEditor() -> MacMeetingEditor? {
        guard let layout = layoutProvider() else { return nil }
        return MacMeetingEditor(
            layout: layout, staging: MacRecordingStaging(applicationSupport: support), timeZone: timeZone,
            clock: SystemClock(), transcriber: transcription.transcriber, summarizer: summarizer,
            deletions: transcription.deletions)
    }

    /// True when the title was saved; a refusal is shown in `message`.
    func rename(key: String, to title: String) async -> Bool {
        if busyKeys.contains(key) {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        guard let editor = makeEditor() else {
            message = MacMeetingEditError.notFound.message
            return false
        }
        let failure = await Task.detached { () -> MacMeetingEditError? in
            do {
                try editor.rename(key: key, to: title)
                return nil
            } catch let error as MacMeetingEditError {
                return error
            } catch {
                return .couldNotSave
            }
        }.value
        if let failure {
            message = failure.message
            return false
        }
        refresh()
        if isSearching { await search() }
        return true
    }

    /// True when the meeting was deleted; a refusal is shown in `message`.
    func delete(key: String) async -> Bool {
        if busyKeys.contains(key) {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        guard let editor = makeEditor() else {
            message = MacMeetingEditError.notFound.message
            return false
        }
        let failure = await Task.detached { () -> MacMeetingEditError? in
            do {
                _ = try await editor.delete(key: key)
                return nil
            } catch let error as MacMeetingEditError {
                return error
            } catch {
                return .couldNotDelete
            }
        }.value
        if let failure {
            message = failure.message
            return false
        }
        if selection == key { select(nil) }
        transcription.runPass()
        refresh()
        if isSearching { await search() }
        return true
    }

    /// Delete Recording: removes the meeting's audio and keeps everything else.
    /// True when the audio was removed; a refusal is shown in `message`.
    func deleteRecording(key: String) async -> Bool {
        if busyKeys.contains(key) {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        guard let editor = makeEditor() else {
            message = AudioRemovalError.notFound.message(for: .mac)
            return false
        }
        let failure = await Task.detached { () -> AudioRemovalError? in
            do {
                _ = try await editor.deleteRecording(key: key)
                return nil
            } catch let error as AudioRemovalError {
                return error
            } catch {
                return .couldNotRemove
            }
        }.value
        if let failure { message = failure.message(for: .mac) }
        // Some files may be gone even after couldNotRemove.
        if failure == nil || failure == .couldNotRemove {
            refresh()
            if selection == key { reloadDetail() }
            if isSearching { await search() }
        }
        return failure == nil
    }

    // MARK: Move to another context

    /// The Move to submenu's entries for these meetings.
    func moveChoices(for keys: Set<String>) -> [MoveChoice] {
        let choices = layoutProvider().map { MeetingMoveMenu.choices(forKeys: Array(keys), layout: $0) }
            ?? MeetingMoveMenu.choices(forKeys: Array(keys))
        return choices.map {
            MoveChoice(id: $0.id, title: $0.title, isEnabled: $0.isEnabled)
        }
    }

    /// The keys in the order the list shows them; keys not in the list follow, sorted.
    private func inListOrder(_ keys: Set<String>) -> [String] {
        let listed = libraryRows.map(\.id).filter { keys.contains($0) }
        let rest = keys.subtracting(listed).sorted {
            $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) { $0.value < $1.value }
        }
        return listed + rest
    }

    /// Moves each meeting to "business", "personal" or "root" (the meetings folder itself).
    /// True when every meeting moved (or was already there) and every meeting.json
    /// was updated; a refusal or warning is shown in `message`.
    func move(keys: Set<String>, to destinationID: String) async -> Bool {
        guard let destination = RecordingDestination(stagingFolderName: destinationID), !keys.isEmpty else {
            return false
        }
        if isImporting() {
            message = MacMeetingMoveError.beingImported.message
            return false
        }
        if isMovingEarlierMeetings {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        if !busyKeys.isDisjoint(with: keys) {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        guard let layout = layoutProvider() else {
            message = MacMeetingMoveError.notFound.message
            return false
        }
        let mover = MacMeetingMover(
            layout: layout, staging: MacRecordingStaging(applicationSupport: support), timeZone: timeZone,
            clock: SystemClock(), transcriber: transcription.transcriber, summarizer: summarizer)
        // A destination whose folder cannot be reached refuses the whole move; nothing changes.
        if let refusal = mover.destinationRefusal(destination) {
            message = refusal.message
            return false
        }
        busyKeys.formUnion(keys)
        let ordered = inListOrder(keys)
        let before = selectedKeys
        let mark = userSelectionChanges
        let report = await Task.detached { await mover.move(keys: ordered, to: destination) }.value
        for _ in report.moved { logger.info("meeting moved") }
        for _ in report.refused { logger.info("meeting move refused") }
        message = report.message
        if userSelectionChanges == mark { setSelection(many: report.followingSelection(before)) }
        refresh()
        transcription.runPass()
        runSummaryPass()
        if isSearching { await search() }
        busyKeys.subtract(keys)
        return report.refused.isEmpty && report.moved.allSatisfy { $0.recordUpdated }
    }

    // MARK: Move a context's earlier meetings

    /// Moves every meeting from the reachable earlier folders of `context`
    /// into its current folder, one at a time, with the same mover as Move to
    /// (one rename each). Returns the text Settings shows. Never throws.
    /// `progress(done, total)` runs on the main actor after each meeting.
    func moveEarlierMeetings(of context: MeetingContext,
                             progress: @escaping @MainActor (Int, Int) -> Void) async -> String {
        if isMovingEarlierMeetings { return MacMeetingMoveError.beingChanged.message }
        if isImporting() { return MacMeetingMoveError.beingImported.message }
        // The context folders are resolved again, so a drive plugged in since the last scan counts.
        guard let layout = scanLayoutProvider() else { return MacMeetingMoveError.notFound.message }
        isMovingEarlierMeetings = true
        let zone = timeZone
        let home = MeetingsFolderAccess.realHomeDirectory()
        let made = await Task.detached {
            try? EarlierMeetingsPlan.make(layout: layout, context: context, timeZone: zone, home: home)
        }.value
        guard let plan = made else {
            isMovingEarlierMeetings = false
            return EarlierMeetingsText.couldNotRead
        }
        let planned = plan.keys
        if !busyKeys.isDisjoint(with: planned) {
            isMovingEarlierMeetings = false
            return MacMeetingMoveError.beingChanged.message
        }
        busyKeys.formUnion(planned)
        let before = selectedKeys
        let mark = userSelectionChanges
        let base = MacMeetingMover(
            layout: layout, staging: MacRecordingStaging(applicationSupport: support), timeZone: timeZone,
            clock: SystemClock(), transcriber: transcription.transcriber, summarizer: summarizer)
        let mover = MacEarlierMeetingsMover(mover: base, layout: layout)
        let importing = isImporting
        let report = await Task.detached {
            await mover.run(plan, isImporting: { await importing() },
                            progress: { done, total in await progress(done, total) })
        }.value
        // Counts only: no title, key, path or folder name.
        logger.info("earlier meetings moved \(report.movedCount) of \(report.total), refused \(report.refused.count), other disk \(report.otherVolumeFolders.count)")
        if userSelectionChanges == mark { setSelection(many: report.followingSelection(before)) }
        busyKeys.subtract(planned)
        isMovingEarlierMeetings = false
        refresh()
        transcription.runPass()
        runSummaryPass()
        if isSearching { await search() }
        return report.message
    }

    // MARK: Transcribe Again

    /// The qualifying meetings among `keys`, in the list's order.
    func transcribeAgainKeys(for keys: Set<String>) -> [String] {
        survey.offeredKeys(inListOrder(keys))
    }

    /// The confirmation's title and message for these meetings; nil for none.
    func transcribeAgainPrompt(for keys: [String]) -> (title: String, message: String)? {
        guard !keys.isEmpty else { return nil }
        let titles = keys.map { key in
            libraryRows.first(where: { $0.id == key })?.title ?? (detail?.key == key ? detail?.title : nil) ?? key
        }
        let anyNotes = keys.contains { key in
            libraryRows.first(where: { $0.id == key })?.hasNotes ?? (detail?.key == key && detail?.hasNotes == true)
        }
        return (MacTranscribeAgain.confirmationTitle(titles: titles),
                MacTranscribeAgain.confirmationMessage(count: keys.count, anyNotes: anyNotes))
    }

    /// Keeps each transcript, marks the meetings and starts the transcriber.
    /// True when none was refused; a refusal is shown in `message`.
    func transcribeAgain(keys: [String]) async -> Bool {
        if keys.contains(where: { busyKeys.contains($0) }) {
            message = MacMeetingMoveError.beingChanged.message
            return false
        }
        guard let layout = layoutProvider() else {
            message = MacTranscribeAgainError.notFound.message
            return false
        }
        busyKeys.formUnion(keys)
        let actions = MacTranscribeAgainActions(
            layout: layout, staging: MacRecordingStaging(applicationSupport: support), timeZone: timeZone,
            clock: SystemClock(), transcriber: transcription.transcriber, summarizer: summarizer)
        let report = await Task.detached { await actions.request(keys: keys) }.value
        for _ in report.requested { logger.info("meeting marked to transcribe again") }
        for _ in report.refused { logger.info("transcribe again refused") }
        message = report.message
        if !report.requested.isEmpty { transcription.noteWorkStarted() }
        refresh()
        if let key = selection, keys.contains(key) { reloadDetail() }
        busyKeys.subtract(keys)
        return report.refused.isEmpty
    }

    // MARK: Finder and pasteboard

    func revealInFinder(key: String) {
        guard let layout = layoutProvider(), let folder = MacMeetingsLocation.folder(key: key, in: layout) else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }

    func copyRecordingPointer(key: String) {
        guard let layout = layoutProvider(), let folder = MacMeetingsLocation.folder(key: key, in: layout) else {
            return
        }
        pasteboard.clearContents()
        pasteboard.setString(RecordingPointer.line(for: folder.url), forType: .string)
    }

    // MARK: For the debug support

    #if DEBUG
    /// Sets the flag a run holds, so a test can see what it refuses.
    func setMovingEarlierForTesting(_ on: Bool) { isMovingEarlierMeetings = on }
    #endif
    var openDetailTask: Task<Void, Never>? { detailTask }
    var openRefreshTask: Task<Void, Never>? { refreshTask }
    func waitForTranscriberIdle() async { await transcription.transcriber.waitForIdle() }
    var pasteboardString: String? { pasteboard.string(forType: .string) }
    func releasePasteboard() { pasteboard.releaseGlobally() }
}
