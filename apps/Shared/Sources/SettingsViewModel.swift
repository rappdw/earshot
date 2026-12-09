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

    static let notSetUpText = "Not set up"
    static let missingFolderText = "This folder cannot be found."
    static let removeHelpText = "earshot forgets this folder. Nothing in it is changed or deleted."

    init(services: AppServices, earmarkTransport: (any HTTPTransport)? = nil,
         onContextFoldersChanged: (@MainActor () -> Void)? = nil) {
        self.services = services
        self.earmarkTransport = earmarkTransport
        self.onContextFoldersChanged = onContextFoldersChanged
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
            contextFolderLines = ContextFolderRows.rows(layout: layout, home: home).map {
                ContextFolderLine(id: $0.context.rawValue, title: $0.title, path: $0.path, isMissing: $0.isMissing)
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
