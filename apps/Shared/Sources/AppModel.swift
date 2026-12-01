import EarshotCore
import Foundation
import Observation

enum AppScreen: Equatable { case loading, setup, chooseMeetingsFolder, ready }

/// Which screen the app shows, and the one place a rejected token is handled.
@MainActor @Observable
final class AppModel {
    private(set) var route: AppRoute = .loading
    let services: AppServices
    /// The Mac folder chooser's last refusal, as text.
    private(set) var folderMessage: String?

    @ObservationIgnored private var tokenState: StoredTokenState = .absent
    #if os(macOS)
    /// Called at the end of launch() when the meetings folder is available:
    /// the recorder delivers waiting recordings then, which includes a new
    /// folder having been chosen.
    @ObservationIgnored var onMeetingsFolderAvailable: (@MainActor () -> Void)?
    #endif
    @ObservationIgnored private var settingsModel: SettingsViewModel?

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
        #else
        folder = .notNeeded
        #endif
        route = AppRouting.launch(serverURLText: StoredConfiguration.serverURLText(in: services.preferences),
                                  token: state, meetingsFolder: folder)
        #if os(macOS)
        if folder == .available { onMeetingsFolderAvailable?() }
        #endif
    }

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
                              onSaved: { [weak self] in await self?.launch() })
    }

    /// One model for the life of the app, so a Settings window that is
    /// rebuilt keeps what is typed in it.
    func makeSettingsModel() -> SettingsViewModel {
        if let settingsModel { return settingsModel }
        let model = SettingsViewModel(services: services)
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
