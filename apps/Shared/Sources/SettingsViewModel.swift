import EarshotCore
import Foundation
import Observation

/// The settings screen. Edits go to a draft that Save validates.
@MainActor @Observable
final class SettingsViewModel {
    private let services: AppServices
    /// Where the whoami lookup goes: the 401 watch in the app, the plain
    /// transport when nil.
    private let earmarkTransport: (any HTTPTransport)?
    private var editor: SettingsEditor
    private var folderIssue: SetupIssue?

    private(set) var serverText: String = SettingsViewModel.notSetUpText
    private(set) var tokenStatusText: String = ""
    /// Whose token is stored, as earmark's whoami says; nil when not asked.
    private(set) var holderText: String?
    private(set) var hasStoredToken = false
    private(set) var meetingsFolderPath: String?

    static let notSetUpText = "Not set up"

    init(services: AppServices, earmarkTransport: (any HTTPTransport)? = nil) {
        self.services = services
        self.earmarkTransport = earmarkTransport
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
    var message: String? { editor.message ?? folderIssue?.message }

    /// Reads the token state off the main actor (the Keychain blocks) and the
    /// stored values. Drops an unsaved draft.
    func load() async {
        let store = services.tokenStore
        let state = await Task.detached { StoredTokenState.read(from: store) }.value
        applyTokenState(state)
        editor = SettingsEditor(saved: StoredConfiguration.settings(in: services.preferences))
        folderIssue = nil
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
    }

    #if os(macOS)
    func changeMeetingsFolder() {
        guard let choice = services.meetingsFolder.choose() else { return }
        switch choice {
        case .failed(let issue):
            folderIssue = issue
        case .chosen(_, _, let bookmark):
            folderIssue = nil
            if services.meetingsFolder.store(bookmark: bookmark) != .available {
                folderIssue = .meetingsFolderNotKept
            }
            refreshStored()
        }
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
        #endif
    }
}
