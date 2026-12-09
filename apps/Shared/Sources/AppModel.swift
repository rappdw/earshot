import EarshotCore
import Foundation
import Observation

enum AppScreen: Equatable { case loading, setup, chooseMeetingsFolder, ready }

/// An address a setup link put forward. `serial` changes with every accepted
/// link, so the same address twice still reaches the setup screen.
struct LinkedAddress: Equatable {
    let serial: Int
    let endpoint: EarmarkEndpoint
}

/// Which screen the app shows, and the one place a rejected token is handled.
@MainActor @Observable
final class AppModel {
    private(set) var route: AppRoute = .loading
    let services: AppServices
    /// The Mac folder chooser's last refusal, as text.
    private(set) var folderMessage: String?
    /// The address from the last accepted setup link, while the first-run
    /// setup screen can take it.
    private(set) var linkedAddress: LinkedAddress?
    /// Why the last setup link was refused, as text for an alert.
    private(set) var linkMessage: String?

    @ObservationIgnored private var tokenState: StoredTokenState = .absent
    #if os(macOS)
    /// Called at the end of launch() when the meetings folder is available:
    /// the recorder delivers waiting recordings then, which includes a new
    /// folder having been chosen.
    @ObservationIgnored var onMeetingsFolderAvailable: (@MainActor () -> Void)?
    /// Called after a context folder is chosen or removed in Settings.
    @ObservationIgnored var onContextFoldersChanged: (@MainActor () -> Void)?
    /// Moves a context's earlier meetings into its current folder and returns
    /// the text to show; set by the app delegate to the library's. Progress is
    /// reported on the main actor as (done, total).
    @ObservationIgnored var moveEarlierMeetings:
        (@MainActor (MeetingContext, @escaping @MainActor (Int, Int) -> Void) async -> String)?
    #endif
    /// iPhone: called when the Settings sheet closes (the record panel's
    /// selector reads the default context again).
    @ObservationIgnored var onSettingsSheetClosed: (@MainActor () -> Void)?
    @ObservationIgnored private var settingsModel: SettingsViewModel?
    @ObservationIgnored private var pendingLinkURL: URL?
    @ObservationIgnored private var linkSerial = 0
    private let linkLogger = AppLogger.app("setup-link")

    init(services: AppServices) {
        self.services = services
    }

    var screen: AppScreen {
        switch route {
        case .loading: return .loading
        case .setup: return .setup
        case .chooseMeetingsFolder: return .chooseMeetingsFolder
        case .ready: return .ready
        }
    }

    var setupModeName: String? {
        if case .setup(let mode, _) = route { return mode.rawValue }
        return nil
    }

    var noticeText: String? {
        switch route {
        case .setup(_, let notice): return notice?.message
        case .chooseMeetingsFolder(let notice): return notice.message
        case .loading, .ready: return nil
        }
    }

    /// The transport every later earmark client is built on: a 401 to a
    /// request that carried the token sends the app to the token screen.
    var earmarkTransport: any HTTPTransport {
        TokenRejectionWatch(wrapping: services.transport) { [weak self] in
            await self?.tokenRejected()
        }
    }

    /// Reads the stored server, the token state (off the main actor, since the
    /// Keychain blocks) and on the Mac the meetings folder, then picks the
    /// route. Safe to call again.
    func launch() async {
        let store = services.tokenStore
        let state = await Task.detached { StoredTokenState.read(from: store) }.value
        tokenState = state
        let folder: MeetingsFolderStatus
        #if os(macOS)
        folder = services.meetingsFolder.restore()
        if folder == .available { services.contextFolders.resolve() }
        #else
        folder = .notNeeded
        #endif
        route = AppRouting.launch(serverURLText: StoredConfiguration.serverURLText(in: services.preferences),
                                  token: state, meetingsFolder: folder)
        #if os(macOS)
        if folder == .available { onMeetingsFolderAvailable?() }
        #endif
        if case .setup(.firstRun, _) = route {
            // The first-run screen keeps the address a link gave it.
        } else {
            linkedAddress = nil
        }
        if let pending = pendingLinkURL {
            pendingLinkURL = nil
            _ = takeSetupLink(pending)
        }
    }

    /// False when the URL is not an earshot:// link: the caller passes it on.
    /// Otherwise the link is applied (SetupLink.disposition) and this is true.
    /// A link fills the first-run address and nothing else; anywhere else it
    /// is refused. Nothing about the link is logged but the kind of refusal.
    @discardableResult
    func takeSetupLink(_ url: URL) -> Bool {
        guard SetupLink.isSetupLink(url) else { return false }
        switch SetupLink.disposition(for: url, route: route) {
        case .fill(let endpoint):
            linkSerial += 1
            linkedAddress = LinkedAddress(serial: linkSerial, endpoint: endpoint)
            linkMessage = nil
            linkLogger.info("setup link accepted")
        case .wait:
            pendingLinkURL = url
        case .refuse(let problem):
            linkMessage = problem.message
            linkLogger.info("setup link refused: \(problem.kind)")
        }
        return true
    }

    func dismissLinkMessage() {
        linkMessage = nil
    }

    /// For tests: the linked address text, or nil.
    var linkedAddressText: String? { linkedAddress?.endpoint.description }

    func tokenRejected() {
        route = AppRouting.afterTokenRejected(route)
    }

    func makeSetupModel(mode: SetupMode? = nil) -> SetupViewModel {
        var resolved = mode ?? .firstRun
        var notice: SetupNotice?
        if case .setup(let routeMode, let routeNotice) = route {
            resolved = mode ?? routeMode
            if resolved == routeMode { notice = routeNotice }
        }
        return SetupViewModel(mode: resolved, services: services, notice: notice,
                              hasStoredToken: tokenState == .present,
                              linkedAddress: resolved == .firstRun ? linkedAddress?.endpoint : nil,
                              onSaved: { [weak self] in await self?.launch() })
    }

    func settingsSheetClosed() { onSettingsSheetClosed?() }

    /// One model for the life of the app, so a Settings window that is
    /// rebuilt keeps what is typed in it.
    func makeSettingsModel() -> SettingsViewModel {
        if let settingsModel { return settingsModel }
        #if os(macOS)
        let model = SettingsViewModel(
            services: services, earmarkTransport: earmarkTransport,
            onContextFoldersChanged: { [weak self] in self?.onContextFoldersChanged?() },
            moveEarlierMeetings: { [weak self] context, progress in
                await self?.moveEarlierMeetings?(context, progress)
            })
        #else
        let model = SettingsViewModel(services: services, earmarkTransport: earmarkTransport)
        #endif
        settingsModel = model
        return model
    }

    #if os(macOS)
    /// A recording could not be delivered: the meetings folder is gone. The
    /// window switches to the folder chooser unless a setup screen is showing.
    func meetingsFolderLost() {
        route = AppRouting.afterMeetingsFolderLost(route)
    }

    /// The folder chooser screen: pick the folder, keep the bookmark, launch again.
    func chooseMeetingsFolder() async {
        guard let choice = services.meetingsFolder.choose() else { return }
        switch choice {
        case .failed(let issue):
            folderMessage = issue.message
        case .chosen(_, _, let bookmark):
            folderMessage = nil
            _ = services.meetingsFolder.store(bookmark: bookmark)
            await launch()
        }
    }
    #endif
}
