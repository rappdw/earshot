import EarshotCore
import Foundation
import Observation

/// One row of Settings' Folders section for a context.
struct ContextFolderLine: Identifiable, Equatable {
    /// "business" or "personal".
    let id: String
    /// "Business folder"
    let title: String
    /// The display path of the current folder.
    let path: String
    let isMissing: Bool
    /// Meetings in this context's reachable earlier folders, at the last count.
    /// 0 on the iPhone.
    var earlierCount = 0
    /// EarlierMeetingsText.countLine(earlierCount); nil when 0.
    var earlierText: String?
}

/// The sheet of the Folders section (step 24s).
enum EarlierMoveSheet: Identifiable, Equatable {
    /// Asks whether to move the meetings of one context ("business" or "personal").
    case prompt(contextName: String, title: String, message: String)
    /// What the move did.
    case result(String)

    var id: String {
        switch self {
        case .prompt(let contextName, _, _): return "prompt-" + contextName
        case .result: return "result"
        }
    }
}

/// An earlier folder that cannot be reached, with a Remove button.
struct EarlierFolderLine: Identifiable, Equatable {
    /// The chosen id.
    let id: String
    let text: String
}

/// The settings screen. Edits go to a draft that Save validates.
@MainActor @Observable
final class SettingsViewModel {
    private let services: AppServices
    /// Where the whoami lookup goes: the 401 watch in the app, the plain
    /// transport when nil.
    private let earmarkTransport: (any HTTPTransport)?
    private var editor: SettingsEditor
    private var folderIssue: SetupIssue?
    /// Why the meetings folder chooser refused a folder that overlaps a context folder.
    private var meetingsFolderRefusalText: String?
    @ObservationIgnored private let onContextFoldersChanged: (@MainActor () -> Void)?
    @ObservationIgnored private let logger = AppLogger.app("settings")
    /// Moves a context's earlier meetings and returns the text to show (macOS). Progress is (done, total).
    @ObservationIgnored private let moveEarlierMeetings:
        (@MainActor (MeetingContext, @escaping @MainActor (Int, Int) -> Void) async -> String?)?
    @ObservationIgnored private var earlierCounts: [MeetingContext: Int] = [:]
    @ObservationIgnored private var countGeneration = 0
    /// The last task started by a choice, the button, Move or Remove. The tests wait for it.
    @ObservationIgnored private(set) var earlierTask: Task<Void, Never>?

    private(set) var serverText: String = SettingsViewModel.notSetUpText
    private(set) var tokenStatusText: String = ""
    /// Whose token is stored, as earmark's whoami says; nil when not asked.
    private(set) var holderText: String?
    private(set) var hasStoredToken = false
    private(set) var meetingsFolderPath: String?

    /// Empty on the iPhone.
    private(set) var contextFolderLines: [ContextFolderLine] = []
    private(set) var earlierFolderLines: [EarlierFolderLine] = []
    /// The last refusal from a context folder Choose, shown in the Folders section.
    private(set) var contextFolderMessage: String?

    /// The sheet that offers the move of earlier meetings, or shows its result.
    var earlierMoveSheet: EarlierMoveSheet?
    /// "Moving 3 of 40 meetings..." while a move runs.
    private(set) var earlierMoveProgressText: String?
    /// "business" or "personal" while that context's meetings are moving.
    private(set) var movingContextName: String?
    var isMovingEarlierMeetings: Bool { movingContextName != nil }
    /// True when a move is wired; the Move Meetings Here button is shown only then.
    var canMoveEarlierMeetings: Bool { moveEarlierMeetings != nil }
    #if DEBUG
    /// Every progress text shown during moves, in order.
    @ObservationIgnored private(set) var earlierProgressLog: [String] = []
    #endif

    static let notSetUpText = "Not set up"
    static let missingFolderText = "This folder cannot be found."
    static let removeHelpText = "\(AppInfo.displayName) forgets this folder. Nothing in it is changed or deleted."

    init(services: AppServices, earmarkTransport: (any HTTPTransport)? = nil,
         onContextFoldersChanged: (@MainActor () -> Void)? = nil,
         moveEarlierMeetings: (@MainActor (MeetingContext, @escaping @MainActor (Int, Int) -> Void) async -> String?)? = nil) {
        self.services = services
        self.earmarkTransport = earmarkTransport
        self.onContextFoldersChanged = onContextFoldersChanged
        self.moveEarlierMeetings = moveEarlierMeetings
        self.editor = SettingsEditor(saved: StoredConfiguration.settings(in: services.preferences))
        refreshStored()
    }

    var userName: String {
        get { editor.draft.userName }
        set { editor.draft.userName = newValue }
    }

    var glossary: String {
        get { editor.draft.glossary }
        set { editor.draft.glossary = newValue }
    }

    /// nil means detect.
    var languageCode: String? {
        get { editor.draft.language }
        set { editor.draft.language = newValue }
    }

    /// "business", "personal", or nil for the meetings folder itself.
    var defaultContextName: String? {
        get { editor.draft.defaultContext?.rawValue }
        set { editor.draft.defaultContext = newValue.flatMap { MeetingContext(rawValue: $0) } }
    }

    var audioRetentionDays: Int {
        get { editor.draft.audioRetentionDays }
        set { editor.draft.audioRetentionDays = newValue }
    }

    var showsRetention: Bool {
        SettingsField.fields(on: services.platform).contains(.audioRetentionDays)
    }

    var showsMeetingsFolder: Bool { services.platform == .mac }
    var hasChanges: Bool { editor.hasChanges }
    var message: String? { editor.message ?? folderIssue?.message ?? meetingsFolderRefusalText }

    /// Reads the token state off the main actor (the Keychain blocks) and the
    /// stored values. Drops an unsaved draft.
    func load() async {
        let store = services.tokenStore
        let state = await Task.detached { StoredTokenState.read(from: store) }.value
        applyTokenState(state)
        editor = SettingsEditor(saved: StoredConfiguration.settings(in: services.preferences))
        folderIssue = nil
        meetingsFolderRefusalText = nil
        #if os(macOS)
        // Reachability now, not as of the last scan.
        _ = services.contextLayout()
        #endif
        refreshStored()
        #if os(macOS)
        await refreshEarlierCounts()
        #endif
        await loadHolder(state)
    }

    /// Asks earmark whose token is stored. Nothing is sent without a stored
    /// token and a stored address. The label is shown only after
    /// TokenHolder.displayLabel, and is never kept or logged.
    private func loadHolder(_ state: StoredTokenState) async {
        guard case .present = state,
              let endpoint = StoredConfiguration.endpoint(in: services.preferences) else {
            holderText = nil
            return
        }
        holderText = TokenHolderStatus.checking.text
        let store = services.tokenStore
        let token = await Task.detached { try? store.read() }.value
        guard let token else {
            holderText = nil
            return
        }
        let transport = earmarkTransport ?? services.transport
        let status = try? await TokenHolder.lookUp(endpoint: endpoint, token: token, transport: transport)
        holderText = status?.text
    }

    func save() -> Bool {
        editor.save(to: services.preferences)
    }

    func revert() {
        editor.revert()
        folderIssue = nil
        meetingsFolderRefusalText = nil
    }

    #if os(macOS)
    func changeMeetingsFolder() {
        guard let choice = services.meetingsFolder.choose() else { return }
        applyMeetingsFolder(choice)
    }

    /// After the meetings folder panel: refuses a folder that overlaps a
    /// context folder, else keeps it.
    func applyMeetingsFolder(_ choice: MeetingsFolderAccess.Choice) {
        meetingsFolderRefusalText = nil
        switch choice {
        case .failed(let issue):
            folderIssue = issue
        case .chosen(let url, _, let bookmark):
            folderIssue = nil
            if let layout = services.layout(),
               let refusal = ContextFolderChoice.meetingsFolderRefusal(url, layout: layout) {
                meetingsFolderRefusalText = refusal.message(for: nil)
                return
            }
            if services.meetingsFolder.store(bookmark: bookmark) != .available {
                folderIssue = .meetingsFolderNotKept
            }
            refreshStored()
        }
    }

    /// The panel for a context's folder, then applyContextFolder.
    func chooseContextFolder(_ contextName: String) {
        guard let context = MeetingContext(rawValue: contextName), let layout = services.contextLayout(),
              let url = services.contextFolders.pickFolder(for: context, layout: layout) else { return }
        applyContextFolder(url, contextName: contextName)
    }

    /// After the panel: adopt, message, hook, reload.
    func applyContextFolder(_ url: URL, contextName: String) {
        meetingsFolderRefusalText = nil
        guard let context = MeetingContext(rawValue: contextName), let layout = services.contextLayout() else {
            return
        }
        switch services.contextFolders.adopt(url, for: context, layout: layout) {
        case .refused(let text):
            contextFolderMessage = text
        case .changed:
            contextFolderMessage = nil
            onContextFoldersChanged?()
            earlierTask = Task { await self.prepareEarlierMove(context) }
        case .unchanged:
            contextFolderMessage = nil
        }
        refreshStored()
    }

    /// Forgets an earlier folder. No file is touched.
    func removeEarlierFolder(id: String) {
        guard services.contextFolders.remove(earlierID: id) else { return }
        logger.info("earlier folder removed")
        onContextFoldersChanged?()
        refreshStored()
        earlierTask = Task { await self.refreshEarlierCounts() }
    }

    // MARK: Earlier meetings

    /// Counts the meetings in every context's reachable earlier folders, off
    /// the main actor, and shows the counts. A failed or cancelled count keeps
    /// the old values; a count that a newer one overtakes is dropped.
    func refreshEarlierCounts() async {
        countGeneration += 1
        let generation = countGeneration
        guard let layout = services.contextLayout() else {
            earlierCounts = [:]
            refreshStored()
            return
        }
        let zone = TimeZone.current
        let counts = await Task.detached { try? EarlierMeetings.counts(layout: layout, timeZone: zone) }.value
        guard generation == countGeneration, let counts else { return }
        earlierCounts = counts
        refreshStored()
    }

    /// Counts again, then asks whether to move when the context still has
    /// meetings in earlier folders and no move runs.
    private func prepareEarlierMove(_ context: MeetingContext) async {
        await refreshEarlierCounts()
        let count = earlierCounts[context] ?? 0
        guard count > 0, !isMovingEarlierMeetings, moveEarlierMeetings != nil,
              let layout = services.layout() else { return }
        let name = EarlierMeetings.destinationName(layout: layout, context: context)
        earlierMoveSheet = .prompt(
            contextName: context.rawValue,
            title: EarlierMeetingsText.promptTitle(count: count, context: context, destinationName: name),
            message: EarlierMeetingsText.promptMessage(context: context, destinationName: name))
    }

    /// The Move Meetings Here button: a fresh count, then the sheet.
    func offerEarlierMove(_ contextName: String) {
        guard let context = MeetingContext(rawValue: contextName), !isMovingEarlierMeetings else { return }
        earlierTask = Task { await self.prepareEarlierMove(context) }
    }

    /// The sheet's Move: runs the move and shows its result.
    func confirmEarlierMove() {
        guard case .prompt(let contextName, _, _)? = earlierMoveSheet,
              let context = MeetingContext(rawValue: contextName),
              let move = moveEarlierMeetings, !isMovingEarlierMeetings else { return }
        let count = earlierCounts[context] ?? 0
        earlierMoveSheet = nil
        movingContextName = contextName
        earlierMoveProgressText = EarlierMeetingsText.progress(done: 0, total: count)
        earlierTask = Task {
            let text = await move(context) { [weak self] done, total in
                self?.showEarlierProgress(done: done, total: total)
            }
            self.movingContextName = nil
            self.earlierMoveProgressText = nil
            if let text { self.earlierMoveSheet = .result(text) }
            await self.refreshEarlierCounts()
        }
    }

    /// Not Now and OK. Nothing moves.
    func dismissEarlierMoveSheet() {
        earlierMoveSheet = nil
    }

    private func showEarlierProgress(done: Int, total: Int) {
        let text = EarlierMeetingsText.progress(done: done, total: total)
        earlierMoveProgressText = text
        #if DEBUG
        earlierProgressLog.append(text)
        #endif
    }
    #endif

    private func applyTokenState(_ state: StoredTokenState) {
        switch state {
        case .present:
            hasStoredToken = true
            tokenStatusText = "A token is stored on this device."
        case .absent:
            hasStoredToken = false
            tokenStatusText = "No token is stored on this device."
        case .unreadable(let error):
            hasStoredToken = false
            tokenStatusText = SetupNotice.keychainUnavailable(error).message
        }
    }

    private func refreshStored() {
        serverText = StoredConfiguration.serverURLText(in: services.preferences) ?? Self.notSetUpText
        #if os(macOS)
        if let folder = services.meetingsFolder.current {
            meetingsFolderPath = MeetingsFolderLocation.displayPath(
                folder, home: MeetingsFolderAccess.realHomeDirectory())
        } else {
            meetingsFolderPath = nil
        }
        if let layout = services.layout() {
            let home = MeetingsFolderAccess.realHomeDirectory()
            contextFolderLines = ContextFolderRows.rows(layout: layout, home: home).map { row in
                let count = earlierCounts[row.context] ?? 0
                return ContextFolderLine(
                    id: row.context.rawValue, title: row.title, path: row.path, isMissing: row.isMissing,
                    earlierCount: count, earlierText: count > 0 ? EarlierMeetingsText.countLine(count) : nil)
            }
            earlierFolderLines = ContextFolderRows.unreachableEarlier(layout: layout).map {
                EarlierFolderLine(id: $0.id, text: $0.text)
            }
        } else {
            contextFolderLines = []
            earlierFolderLines = []
        }
        #endif
    }
}
